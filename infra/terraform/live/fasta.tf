# FaSta loader: status of every DB elevator and escalator (FaSta API), every 15 minutes.
# Each changed status is a new version of sat_facility_status (dim_facility is SCD2).
# Same package as the poller (scripts/build_lambda.sh).

resource "aws_iam_role" "fasta" {
  name               = "bahn-pulse-fasta-loader"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

data "aws_iam_policy_document" "fasta" {
  statement {
    sid       = "WriteBronzeStada"
    actions   = ["s3:PutObject"]
    resources = ["${module.bronze_bucket.arn}/fasta/*"]
  }

  statement {
    sid     = "ReadDbApiKeys"
    actions = ["ssm:GetParameters"]
    resources = [
      for name in values(local.db_api_params) :
      "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter${name}"
    ]
  }

  statement {
    sid       = "WriteLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.fasta.arn}:*"]
  }
}

resource "aws_iam_role_policy" "fasta" {
  name   = "fasta-loader"
  role   = aws_iam_role.fasta.id
  policy = data.aws_iam_policy_document.fasta.json
}

resource "aws_cloudwatch_log_group" "fasta" {
  name              = "/aws/lambda/bahn-pulse-fasta"
  retention_in_days = 14
}

resource "aws_lambda_function" "fasta" {
  function_name    = "bahn-pulse-fasta"
  description      = "Status of all DB elevators and escalators into bronze (every 15 min)"
  role             = aws_iam_role.fasta.arn
  runtime          = "python3.12"
  architectures    = ["arm64"]
  handler          = "bahn_pulse.ingestion.fasta.handler"
  filename         = data.archive_file.poller.output_path
  source_code_hash = data.archive_file.poller.output_base64sha256
  memory_size      = 256
  timeout          = 120 # one call, ~2 s

  environment {
    variables = {
      BRONZE_BUCKET      = module.bronze_bucket.id
      DB_CLIENT_ID_PARAM = local.db_api_params.client_id
      DB_API_KEY_PARAM   = local.db_api_params.api_key
    }
  }

  depends_on = [aws_cloudwatch_log_group.fasta, aws_iam_role_policy.fasta]
}

resource "aws_lambda_function_event_invoke_config" "fasta" {
  function_name          = aws_lambda_function.fasta.function_name
  maximum_retry_attempts = 0 # the next run is 15 minutes later
}

data "aws_iam_policy_document" "scheduler_fasta" {
  statement {
    actions   = ["lambda:InvokeFunction"]
    resources = [aws_lambda_function.fasta.arn]
  }
}

resource "aws_iam_role_policy" "scheduler_fasta" {
  name   = "invoke-fasta"
  role   = aws_iam_role.scheduler.id
  policy = data.aws_iam_policy_document.scheduler_fasta.json
}

resource "aws_scheduler_schedule" "fasta" {
  name                         = "bahn-pulse-fasta-15min"
  schedule_expression          = "rate(15 minutes)"
  schedule_expression_timezone = "UTC"
  state                        = var.poller_enabled ? "ENABLED" : "DISABLED"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_function.fasta.arn
    role_arn = aws_iam_role.scheduler.arn
    input    = jsonencode({})

    retry_policy {
      maximum_retry_attempts = 0
    }
  }
}
