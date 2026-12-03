# One CloudWatch dashboard for every loader (ETL) and the bronze bucket.
# Free: the first 3 dashboards per account cost nothing. The Logs Insights widgets scan a few MB
# of logs each time the dashboard is opened (fractions of a cent).

locals {
  loader_functions = merge(
    { for tier, fn in aws_lambda_function.poller : "openboards-tier${tier}" => fn.function_name },
    {
      gtfs           = aws_lambda_function.gtfs.function_name
      openmeteo      = aws_lambda_function.openmeteo.function_name
      "dwd-warnings" = aws_lambda_function.dwd_warnings.function_name
      holidays       = aws_lambda_function.holidays.function_name
      stada          = aws_lambda_function.stada.function_name
      fasta          = aws_lambda_function.fasta.function_name
      dbt            = aws_lambda_function.dbt.function_name
    }
  )
  loader_log_groups = concat(
    [for lg in aws_cloudwatch_log_group.poller : lg.name],
    [
      aws_cloudwatch_log_group.gtfs.name,
      aws_cloudwatch_log_group.openmeteo.name,
      aws_cloudwatch_log_group.dwd_warnings.name,
      aws_cloudwatch_log_group.holidays.name,
      aws_cloudwatch_log_group.stada.name,
      aws_cloudwatch_log_group.fasta.name,
      aws_cloudwatch_log_group.dbt.name,
    ]
  )
  log_sources = join(" | ", [for lg in local.loader_log_groups : "SOURCE '${lg}'"])

  lambda_metric = { for stat in ["Invocations", "Errors", "Duration", "Throttles"] : stat => [
    for label, fn in local.loader_functions : ["AWS/Lambda", stat, "FunctionName", fn, { label = label }]
  ] }

  console = "https://${var.region}.console.aws.amazon.com"
}

resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "bahn-pulse"

  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "text"
        x      = 0
        y      = 0
        width  = 24
        height = 2
        properties = {
          markdown = join("", [
            "## Bahn Pulse: ingestion (bronze), dbt and alerts\n",
            "8 loaders on EventBridge Scheduler -> Lambda -> S3 bronze. ",
            "[Lambda functions](${local.console}/lambda/home?region=${var.region}#/functions?f0=true&n0=false&op=and&v0=bahn-pulse) | ",
            "[Schedules](${local.console}/scheduler/home?region=${var.region}#schedules) | ",
            "[Athena query editor](${local.console}/athena/home?region=${var.region}#/query-editor) | ",
            "[Glue tables](${local.console}/glue/home?region=${var.region}#/v2/data-catalog/tables) | ",
            "[Bronze bucket](https://s3.console.aws.amazon.com/s3/buckets/${module.bronze_bucket.id}?region=${var.region})",
          ])
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 2
        width  = 12
        height = 6
        properties = {
          title   = "Runs per hour"
          region  = var.region
          view    = "timeSeries"
          stacked = false
          stat    = "Sum"
          period  = 3600
          metrics = local.lambda_metric["Invocations"]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 2
        width  = 12
        height = 6
        properties = {
          title   = "Failed runs (errors and timeouts) per hour"
          region  = var.region
          view    = "timeSeries"
          stacked = true
          stat    = "Sum"
          period  = 3600
          metrics = local.lambda_metric["Errors"]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 8
        width  = 12
        height = 6
        properties = {
          title   = "Run duration, max (ms). Timeouts: tier1 110 s, tier2 540 s, tier3 840 s, openmeteo 900 s"
          region  = var.region
          view    = "timeSeries"
          stat    = "Maximum"
          period  = 3600
          metrics = local.lambda_metric["Duration"]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 8
        width  = 6
        height = 6
        properties = {
          title  = "Bronze size (GB, daily)"
          region = var.region
          view   = "timeSeries"
          stat   = "Average"
          period = 86400
          metrics = [
            [{ expression = "m1 / 1000000000", label = "GB", id = "e1" }],
            ["AWS/S3", "BucketSizeBytes", "BucketName", module.bronze_bucket.id, "StorageType", "StandardStorage", { id = "m1", visible = false }],
          ]
        }
      },
      {
        type   = "metric"
        x      = 18
        y      = 8
        width  = 6
        height = 6
        properties = {
          title  = "Bronze objects (daily) and Athena GB scanned"
          region = var.region
          view   = "timeSeries"
          period = 86400
          metrics = [
            ["AWS/S3", "NumberOfObjects", "BucketName", module.bronze_bucket.id, "StorageType", "AllStorageTypes", { stat = "Average", label = "objects" }],
            [{ expression = "a1 / 1000000000", label = "Athena GB scanned", id = "e2", yAxis = "right" }],
            ["AWS/Athena", "ProcessedBytes", "WorkGroup", aws_athena_workgroup.main.name, { id = "a1", stat = "Sum", visible = false }],
          ]
        }
      },
      {
        type   = "log"
        x      = 0
        y      = 14
        width  = 24
        height = 6
        properties = {
          title  = "Latest run results (one line per run)"
          region = var.region
          view   = "table"
          query = join("", [
            local.log_sources,
            " | fields @timestamp, @log, @message",
            " | filter @message like /stats=|result=|Loaded |copied|Wrote /",
            " | sort @timestamp desc | limit 30",
          ])
        }
      },
      {
        type   = "log"
        x      = 0
        y      = 20
        width  = 24
        height = 6
        properties = {
          title  = "Errors and timeouts"
          region = var.region
          view   = "table"
          query = join("", [
            local.log_sources,
            " | fields @timestamp, @log, @message",
            " | filter @message like /ERROR|Status: timeout|Task timed out/",
            " | sort @timestamp desc | limit 30",
          ])
        }
      },
      {
        type   = "alarm"
        x      = 0
        y      = 26
        width  = 8
        height = 6
        properties = {
          title = "Alarms (e-mail via SNS bahn-pulse-alerts)"
          alarms = [
            aws_cloudwatch_metric_alarm.tier1_stopped.arn,
            aws_cloudwatch_metric_alarm.api_errors.arn,
            aws_cloudwatch_metric_alarm.lambda_errors.arn,
            aws_cloudwatch_metric_alarm.dbt_failed.arn,
            aws_cloudwatch_metric_alarm.dbt_not_run.arn,
          ]
        }
      },
      {
        type   = "metric"
        x      = 8
        y      = 26
        width  = 8
        height = 6
        properties = {
          title       = "OpenBoards failed calls (%, per run average)"
          region      = var.region
          view        = "timeSeries"
          stat        = "Average"
          period      = 600
          metrics     = [for t in ["1", "2", "3"] : ["BahnPulse", "ErrorRate", "Tier", t, { label = "tier ${t}" }]]
          annotations = { horizontal = [{ label = "alarm (tier 1, 30 min)", value = 20 }] }
          yAxis       = { left = { min = 0, max = 100 } }
        }
      },
      {
        type   = "metric"
        x      = 16
        y      = 26
        width  = 8
        height = 6
        properties = {
          title  = "Nightly runs (Dagster + dbt): warnings, failures, duration"
          region = var.region
          view   = "timeSeries"
          period = 86400
          metrics = [
            ["BahnPulse", "Warnings", { stat = "Maximum", label = "warnings" }],
            ["BahnPulse", "Failures", { stat = "Maximum", label = "failures" }],
            ["BahnPulse", "DurationSeconds", { stat = "Maximum", label = "duration (s)", yAxis = "right" }],
          ]
        }
      },
    ]
  })
}

output "dashboard_url" {
  description = "CloudWatch dashboard with every loader."
  value       = "${local.console}/cloudwatch/home?region=${var.region}#dashboards/dashboard/${aws_cloudwatch_dashboard.main.dashboard_name}"
}
