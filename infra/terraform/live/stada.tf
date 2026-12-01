# StaDa loader: weekly snapshot of all DB stations (StaDa API). Every snapshot is a version of
# sat_station_stada, so dim_station (SCD2) tracks station changes.
# Same package as the poller (scripts/build_lambda.sh).

resource "aws_iam_role" "stada" {
  name               = "bahn-pulse-stada-loader"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

data "aws_iam_policy_document" "stada" {
  statement {
    sid       = "WriteBronzeStada"
    actions   = ["s3:PutObject"]
    resources = ["${module.bronze_bucket.arn}/stada/*"]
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
    resources = ["${aws_cloudwatch_log_group.stada.arn}:*"]
  }
}

resource "aws_iam_role_policy" "stada" {
  name   = "stada-loader"
  role   = aws_iam_role.stada.id
  policy = data.aws_iam_policy_document.stada.json
}

resource "aws_cloudwatch_log_group" "stada" {
  name              = "/aws/lambda/bahn-pulse-stada"
  retention_in_days = 14
}

resource "aws_lambda_function" "stada" {
  function_name    = "bahn-pulse-stada"
  description      = "Weekly snapshot of all StaDa stations into bronze"
  role             = aws_iam_role.stada.arn
  runtime          = "python3.12"
  architectures    = ["arm64"]
  handler          = "bahn_pulse.ingestion.stada_stations.handler"
  filename         = data.archive_file.poller.output_path
  source_code_hash = data.archive_file.poller.output_base64sha256
  memory_size      = 256
  timeout          = 120

  environment {
    variables = {
      BRONZE_BUCKET      = module.bronze_bucket.id
      DB_CLIENT_ID_PARAM = local.db_api_params.client_id
      DB_API_KEY_PARAM   = local.db_api_params.api_key
    }
  }

  depends_on = [aws_cloudwatch_log_group.stada, aws_iam_role_policy.stada]
}

resource "aws_lambda_function_event_invoke_config" "stada" {
  function_name          = aws_lambda_function.stada.function_name
  maximum_retry_attempts = 0 # next week's run takes a new snapshot anyway
}

data "aws_iam_policy_document" "scheduler_stada" {
  statement {
    actions   = ["lambda:InvokeFunction"]
    resources = [aws_lambda_function.stada.arn]
  }
}

resource "aws_iam_role_policy" "scheduler_stada" {
  name   = "invoke-stada"
  role   = aws_iam_role.scheduler.id
  policy = data.aws_iam_policy_document.scheduler_stada.json
}

resource "aws_scheduler_schedule" "stada" {
  name                         = "bahn-pulse-stada-weekly"
  schedule_expression          = "cron(15 4 ? * MON *)"
  schedule_expression_timezone = "UTC"
  state                        = var.poller_enabled ? "ENABLED" : "DISABLED"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_function.stada.arn
    role_arn = aws_iam_role.scheduler.arn
    input    = jsonencode({})

    retry_policy {
      maximum_retry_attempts = 0
    }
  }
}
