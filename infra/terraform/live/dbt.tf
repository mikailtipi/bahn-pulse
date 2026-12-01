# dbt in Lambda: `dbt build` once a day at 03:30 UTC (staging, Raw Vault, later the marts).
# Daily, not hourly: Athena bills at least 10 MB per query and a run has ~200 queries, so an
# hourly run cost ~$12/month (measured 2026-12-01); daily is ~$1. The dashboard is a static
# snapshot, so a day of latency costs nothing. 03:30 is after Open-Meteo loads yesterday (02:30).
# Package: scripts/build_dbt_lambda.sh -> build/lambda-dbt (dbt-core, dbt-athena, the dbt project).
# The work runs in Athena; the function only waits for queries, so it needs little memory.
#
# Overlap: incremental staging appends the next bronze hours, so two runs at once would load the
# same hours twice. The 15 min timeout is far below the daily interval, and neither Lambda nor
# the scheduler retries, so runs never overlap. (Reserved concurrency would make that explicit,
# but the account's concurrency limit of 10 leaves nothing to reserve.)

data "archive_file" "dbt" {
  type        = "zip"
  source_dir  = "${path.module}/../../../build/lambda-dbt"
  output_path = "${path.module}/../../../build/dbt.zip"
}

resource "aws_iam_role" "dbt" {
  name               = "bahn-pulse-dbt"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

locals {
  glue_arn_prefix = "arn:aws:glue:${var.region}:${data.aws_caller_identity.current.account_id}"
}

data "aws_iam_policy_document" "dbt" {
  statement {
    sid = "RunAthenaQueries"
    actions = [
      "athena:StartQueryExecution",
      "athena:GetQueryExecution",
      "athena:GetQueryResults",
      "athena:StopQueryExecution",
      "athena:GetWorkGroup",
    ]
    resources = [aws_athena_workgroup.main.arn]
  }

  statement {
    sid       = "AthenaCatalog"
    actions   = ["athena:GetDataCatalog"]
    resources = ["arn:aws:athena:${var.region}:${data.aws_caller_identity.current.account_id}:datacatalog/AwsDataCatalog"]
  }

  statement {
    sid = "ReadBronzeCatalog"
    actions = [
      "glue:GetDatabase",
      "glue:GetDatabases",
      "glue:GetTable",
      "glue:GetTables",
      "glue:GetPartition",
      "glue:GetPartitions",
    ]
    resources = [
      "${local.glue_arn_prefix}:catalog",
      "${local.glue_arn_prefix}:database/bahn_pulse_bronze",
      "${local.glue_arn_prefix}:table/bahn_pulse_bronze/*",
    ]
  }

  statement {
    sid = "ManageLakehouseTables"
    actions = [
      "glue:GetDatabase",
      "glue:GetDatabases",
      "glue:GetTable",
      "glue:GetTables",
      "glue:CreateTable",
      "glue:UpdateTable",
      "glue:DeleteTable",
      "glue:BatchDeleteTable",
      "glue:GetTableVersions",
      "glue:DeleteTableVersion",
      "glue:BatchDeleteTableVersion",
      "glue:GetPartition",
      "glue:GetPartitions",
      "glue:BatchCreatePartition",
      "glue:BatchDeletePartition",
    ]
    resources = concat(
      ["${local.glue_arn_prefix}:catalog"],
      flatten([
        for db in aws_glue_catalog_database.lakehouse : [
          "${local.glue_arn_prefix}:database/${db.name}",
          "${local.glue_arn_prefix}:table/${db.name}/*",
        ]
      ]),
    )
  }

  statement {
    sid       = "ReadBronze"
    actions   = ["s3:GetObject"]
    resources = ["${module.bronze_bucket.arn}/*"]
  }

  statement {
    sid       = "ReadWriteLakehouseAndResults"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:AbortMultipartUpload"]
    resources = ["${module.lakehouse_bucket.arn}/*", "${module.athena_results_bucket.arn}/*"]
  }

  statement {
    sid     = "ListBuckets"
    actions = ["s3:ListBucket", "s3:GetBucketLocation", "s3:ListBucketMultipartUploads"]
    resources = [
      module.bronze_bucket.arn,
      module.lakehouse_bucket.arn,
      module.athena_results_bucket.arn,
    ]
  }

  statement {
    sid       = "WriteLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.dbt.arn}:*"]
  }
}

resource "aws_iam_role_policy" "dbt" {
  name   = "dbt"
  role   = aws_iam_role.dbt.id
  policy = data.aws_iam_policy_document.dbt.json
}

resource "aws_cloudwatch_log_group" "dbt" {
  name              = "/aws/lambda/bahn-pulse-dbt"
  retention_in_days = 14
}

resource "aws_lambda_function" "dbt" {
  function_name    = "bahn-pulse-dbt"
  description      = "Runs dbt build (Athena, Iceberg) over bronze: staging, vault, marts"
  role             = aws_iam_role.dbt.arn
  runtime          = "python3.12"
  architectures    = ["arm64"]
  handler          = "bahn_pulse.transform.dbt_lambda.handler"
  filename         = data.archive_file.dbt.output_path
  source_code_hash = data.archive_file.dbt.output_base64sha256
  memory_size      = 1024 # dbt parses the project on a cold start; more memory = more CPU
  timeout          = 900

  environment {
    variables = {
      ATHENA_RESULTS_BUCKET = module.athena_results_bucket.id
      LAKEHOUSE_BUCKET      = module.lakehouse_bucket.id
    }
  }

  depends_on = [aws_cloudwatch_log_group.dbt, aws_iam_role_policy.dbt]
}

resource "aws_lambda_function_event_invoke_config" "dbt" {
  function_name          = aws_lambda_function.dbt.function_name
  maximum_retry_attempts = 0 # a retry could overlap a manual run; the next day catches up
}

data "aws_iam_policy_document" "scheduler_dbt" {
  statement {
    actions   = ["lambda:InvokeFunction"]
    resources = [aws_lambda_function.dbt.arn]
  }
}

resource "aws_iam_role_policy" "scheduler_dbt" {
  name   = "invoke-dbt"
  role   = aws_iam_role.scheduler.id
  policy = data.aws_iam_policy_document.scheduler_dbt.json
}

resource "aws_scheduler_schedule" "dbt" {
  name                         = "bahn-pulse-dbt-daily"
  schedule_expression          = "cron(30 3 * * ? *)"
  schedule_expression_timezone = "UTC"
  state                        = var.dbt_enabled ? "ENABLED" : "DISABLED"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_function.dbt.arn
    role_arn = aws_iam_role.scheduler.arn
    input    = jsonencode({})

    retry_policy {
      maximum_retry_attempts = 0
    }
  }
}

output "dbt_function" {
  description = "Lambda that runs dbt build once a day."
  value       = aws_lambda_function.dbt.function_name
}
