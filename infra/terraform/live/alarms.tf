# Alerts: CloudWatch alarms -> SNS topic bahn-pulse-alerts -> e-mail.
# The e-mail subscription is created once with the CLI, so the address never enters the public
# repository or the Terraform state:
#   aws sns subscribe --topic-arn <alerts_topic_arn> --protocol email --notification-endpoint <address>
# Cost: 5 alarms and 6 custom metrics (BahnPulse namespace, written as EMF log lines by the
# Lambdas, src/bahn_pulse/metrics.py, and with PutMetricData by the nightly Dagster task) stay inside the free tier (10 alarms, 10 metrics,
# 1,000 e-mails a month). Budget alerts are separate (AWS Budgets, step 2).

resource "aws_sns_topic" "alerts" {
  name = "bahn-pulse-alerts"
}

locals {
  alarm_actions = [aws_sns_topic.alerts.arn]
  tier1_poller  = aws_lambda_function.poller["1"].function_name
}

# Tier 1 runs every 2 minutes (30 an hour). Fewer than 20 = schedule off, throttled or broken.
resource "aws_cloudwatch_metric_alarm" "tier1_stopped" {
  alarm_name          = "bahn-pulse-openboards-tier1-stopped"
  alarm_description   = "Tier 1 poller ran fewer than 20 times in the last hour (normal: 30). Data collection may have stopped."
  namespace           = "AWS/Lambda"
  metric_name         = "Invocations"
  dimensions          = { FunctionName = local.tier1_poller }
  statistic           = "Sum"
  period              = 3600
  evaluation_periods  = 1
  comparison_operator = "LessThanThreshold"
  threshold           = 20
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}

# The poller fails its run above 50 % failed calls (Lambda error); this catches the
# smaller but lasting share: DB's API degraded for half an hour.
resource "aws_cloudwatch_metric_alarm" "api_errors" {
  alarm_name          = "bahn-pulse-openboards-api-errors"
  alarm_description   = "More than 20 % of tier 1 OpenBoards calls failed for 30 minutes (normal: 0 %). DB API outage or expired keys."
  namespace           = "BahnPulse"
  metric_name         = "ErrorRate"
  dimensions          = { Tier = "1" }
  statistic           = "Average"
  period              = 600
  evaluation_periods  = 3
  datapoints_to_alarm = 3
  comparison_operator = "GreaterThanThreshold"
  threshold           = 20
  treat_missing_data  = "notBreaching" # no runs at all: tier1_stopped
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}

# All functions of the account (the metric without dimension). Single one-off failures
# recover on the next run (seen: one tier 1 outage, one DWD timeout in a week).
resource "aws_cloudwatch_metric_alarm" "lambda_errors" {
  alarm_name          = "bahn-pulse-lambda-errors"
  alarm_description   = "3 or more failed Lambda runs (errors or timeouts) in one hour. See the bahn-pulse dashboard, widget 'Errors and timeouts'."
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  statistic           = "Sum"
  period              = 3600
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 3
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
}

# The nightly Dagster task (and the dbt Lambda) report Failures after every run: failed dbt
# tests with severity error, model errors, failed source checks (stale bronze, API errors).
resource "aws_cloudwatch_metric_alarm" "dbt_failed" {
  alarm_name          = "bahn-pulse-dbt-failed"
  alarm_description   = "The nightly run failed or a check with severity error failed. Logs: /ecs/bahn-pulse-dagster, line 'dagster result' (or /aws/lambda/bahn-pulse-dbt for manual runs)."
  namespace           = "BahnPulse"
  metric_name         = "Failures"
  statistic           = "Maximum"
  period              = 3600
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_actions
}

# Daily run at 03:30 UTC: no run reported in any of the last 26 hours = schedule broken or the
# task died before it could report (e.g. out of memory).
resource "aws_cloudwatch_metric_alarm" "dbt_not_run" {
  alarm_name          = "bahn-pulse-dbt-not-run"
  alarm_description   = "No nightly run reported for 26 hours (Dagster task daily at 03:30 UTC). Warehouse is getting stale."
  namespace           = "BahnPulse"
  metric_name         = "DurationSeconds"
  statistic           = "SampleCount"
  period              = 3600
  evaluation_periods  = 26
  datapoints_to_alarm = 26
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  treat_missing_data  = "breaching"
  alarm_actions       = local.alarm_actions
  ok_actions          = local.alarm_actions
}

output "alerts_topic_arn" {
  description = "SNS topic for alarms; subscribe an e-mail address with the CLI (see alarms.tf)."
  value       = aws_sns_topic.alerts.arn
}
