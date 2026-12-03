# Dagster in AWS: the nightly run (source checks + dbt build) as one ECS Fargate task a day.
#
# EventBridge Scheduler starts the task at 03:30 UTC (after Open-Meteo loads yesterday at 02:30).
# The container runs the Dagster job `nightly` in-process (src/bahn_pulse/orchestration/nightly.py)
# and exits: no always-on Dagster server, no database. Run history is Dagster's SQLite storage,
# kept in s3://<lakehouse>/dagster_home/ between runs; scripts/dagster_aws_ui.sh opens it in a
# local Dagster UI. The UI has no login, so it is never exposed publicly.
#
# Cost (eu-central-1, arm64): 1 vCPU + 2 GB for ~10 minutes a day ≈ $0.25/month, a public IPv4
# address only while the task runs (< $0.05/month), ECR storage for the last 5 images
# (~0.3 GB each) ≈ $0.15/month. No NAT gateway: the task runs in the default VPC's public
# subnets with a public IP and accepts no inbound traffic.
#
# The image is built and pushed by the deploy workflow (Dockerfile, tag =
# scripts/dagster_image_tag.sh) before `terraform plan`; the task definition uses the pushed
# image by digest. The dbt Lambda (dbt.tf) stays for seed reloads and manual runs.

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
  filter {
    name   = "default-for-az"
    values = ["true"]
  }
}

resource "aws_ecr_repository" "dagster" {
  name                 = "bahn-pulse-dagster"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true # `terraform destroy` at the end of the project (step 24a)

  image_scanning_configuration {
    scan_on_push = true # basic scanning, free
  }
}

resource "aws_ecr_lifecycle_policy" "dagster" {
  repository = aws_ecr_repository.dagster.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 5 images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 5 }
      action       = { type = "expire" }
    }]
  })
}

# The deploy workflow passes the tag it pushed; a local plan takes the newest image.
data "aws_ecr_image" "dagster" {
  repository_name = aws_ecr_repository.dagster.name
  image_tag       = var.dagster_image_tag
  most_recent     = var.dagster_image_tag == null ? true : null
}

resource "aws_ecs_cluster" "main" {
  name = "bahn-pulse"

  setting {
    name  = "containerInsights"
    value = "disabled" # paid metrics; the task writes its own (BahnPulse namespace)
  }
}

resource "aws_cloudwatch_log_group" "dagster" {
  name              = "/ecs/bahn-pulse-dagster"
  retention_in_days = 14
}

data "aws_iam_policy_document" "ecs_tasks_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

# Used by ECS itself: pull the image, write the container's logs.
resource "aws_iam_role" "dagster_execution" {
  name               = "bahn-pulse-dagster-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}

resource "aws_iam_role_policy_attachment" "dagster_execution" {
  role       = aws_iam_role.dagster_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# Used by the code in the container: the same rights as the dbt Lambda (Athena, Glue, S3),
# plus its run history in the lakehouse bucket (already covered) and its metrics.
resource "aws_iam_role" "dagster_task" {
  name               = "bahn-pulse-dagster-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}

resource "aws_iam_role_policy" "dagster_task_dbt" {
  name   = "dbt"
  role   = aws_iam_role.dagster_task.id
  policy = data.aws_iam_policy_document.dbt.json
}

data "aws_iam_policy_document" "dagster_task" {
  statement {
    sid       = "WriteMetrics"
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"] # PutMetricData has no resource ARN; limited to our namespace below
    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = ["BahnPulse"]
    }
  }
}

resource "aws_iam_role_policy" "dagster_task" {
  name   = "dagster"
  role   = aws_iam_role.dagster_task.id
  policy = data.aws_iam_policy_document.dagster_task.json
}

resource "aws_ecs_task_definition" "dagster" {
  family                   = "bahn-pulse-dagster"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 1024 # Dagster and the dbt process side by side; the work runs in Athena
  memory                   = 2048
  execution_role_arn       = aws_iam_role.dagster_execution.arn
  task_role_arn            = aws_iam_role.dagster_task.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode([{
    name      = "dagster"
    image     = "${aws_ecr_repository.dagster.repository_url}@${data.aws_ecr_image.dagster.image_digest}"
    essential = true
    environment = [
      { name = "AWS_DEFAULT_REGION", value = var.region },
      { name = "BRONZE_BUCKET", value = module.bronze_bucket.id },
      { name = "ATHENA_RESULTS_BUCKET", value = module.athena_results_bucket.id },
      { name = "LAKEHOUSE_BUCKET", value = module.lakehouse_bucket.id },
      { name = "DAGSTER_HOME_BUCKET", value = module.lakehouse_bucket.id },
      { name = "DAGSTER_HOME_PREFIX", value = "dagster_home/" },
    ]
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.dagster.name
        awslogs-region        = var.region
        awslogs-stream-prefix = "nightly"
      }
    }
  }])
}

resource "aws_security_group" "dagster" {
  name        = "bahn-pulse-dagster"
  description = "Nightly Dagster task: no inbound, HTTPS out to AWS APIs and ECR"
  vpc_id      = data.aws_vpc.default.id

  egress {
    description = "HTTPS to AWS service endpoints"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

data "aws_iam_policy_document" "scheduler_dagster" {
  statement {
    actions   = ["ecs:RunTask"]
    resources = ["${aws_ecs_task_definition.dagster.arn_without_revision}:*"]
    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [aws_ecs_cluster.main.arn]
    }
  }
  statement {
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.dagster_execution.arn, aws_iam_role.dagster_task.arn]
  }
}

resource "aws_iam_role_policy" "scheduler_dagster" {
  name   = "run-dagster"
  role   = aws_iam_role.scheduler.id
  policy = data.aws_iam_policy_document.scheduler_dagster.json
}

resource "aws_scheduler_schedule" "dagster" {
  name                         = "bahn-pulse-dagster-nightly"
  schedule_expression          = "cron(30 3 * * ? *)"
  schedule_expression_timezone = "UTC"
  state                        = var.dbt_enabled ? "ENABLED" : "DISABLED"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_ecs_cluster.main.arn
    role_arn = aws_iam_role.scheduler.arn

    ecs_parameters {
      task_definition_arn = aws_ecs_task_definition.dagster.arn
      launch_type         = "FARGATE"
      task_count          = 1

      network_configuration {
        subnets          = data.aws_subnets.default.ids
        security_groups  = [aws_security_group.dagster.id]
        assign_public_ip = true
      }
    }

    retry_policy {
      maximum_retry_attempts = 0 # incremental loads: a retry must not overlap; next night catches up
    }
  }
}

output "dagster_cluster" {
  description = "ECS cluster of the nightly Dagster task."
  value       = aws_ecs_cluster.main.name
}

output "dagster_run_task" {
  description = "Start the nightly Dagster run by hand (AWS CLI)."
  value = join(" ", [
    "aws ecs run-task --cluster ${aws_ecs_cluster.main.name}",
    "--task-definition ${aws_ecs_task_definition.dagster.family} --launch-type FARGATE",
    "--network-configuration 'awsvpcConfiguration={subnets=[${join(",", data.aws_subnets.default.ids)}],securityGroups=[${aws_security_group.dagster.id}],assignPublicIp=ENABLED}'",
  ])
}
