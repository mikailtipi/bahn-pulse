# Cost report

Generated 2026-12-21 with `python -m bahn_pulse.cost.report`. Region eu-central-1, AWS Free plan.
Amounts are usage before credits; the Free plan credits pay all of it.

## Summary

| | |
|---|---|
| Spent since 2026-11-24 (usage) | $6.24 |
| Paid by credits | $6.24 |
| Credits left | $133.44 |
| Plan ends | 2027-05-24 (154 days) |
| Run rate (last 7 complete days) | $0.28 / day, ~$8.53 / month |
| Storage growth (all project buckets) | 4.10 GB / day |
| Projected spend until the plan ends | $83.24 ($43.77 run rate + $39.47 growing storage) |
| Credits left after that | $50.20 |
| Stop events per day (final, last 7 days) | 945,974 (≈ $0.30 per million) |

## Usage by service and month

| Service | 2026-11 | 2026-12 |
|---|---:|---:|
| Amazon Athena | $0.05 | $2.80 |
| Amazon Simple Storage Service | $0.19 | $2.57 |
| AWS Lambda | $0.00 | $0.29 |
| AWS Cost Explorer | $0.00 | $0.15 |
| Amazon Elastic Container Service | $0.00 | $0.11 |
| Amazon EC2 Container Registry (ECR) | $0.00 | $0.06 |
| Amazon Virtual Private Cloud | $0.00 | $0.01 |
| **Total** | **$0.24** | **$6.00** |

## Daily usage (since 2026-12-06; the newest day is incomplete)

| Day | Total | Top service |
|---|---:|---|
| 2026-12-06 | $0.20 | Amazon Simple Storage Service $0.10 |
| 2026-12-07 | $0.20 | Amazon Simple Storage Service $0.10 |
| 2026-12-08 | $0.21 | Amazon Simple Storage Service $0.10 |
| 2026-12-09 | $0.22 | Amazon Simple Storage Service $0.11 |
| 2026-12-10 | $0.23 | Amazon Simple Storage Service $0.11 |
| 2026-12-11 | $0.23 | Amazon Simple Storage Service $0.12 |
| 2026-12-12 | $0.24 | Amazon Simple Storage Service $0.12 |
| 2026-12-13 | $0.24 | Amazon Simple Storage Service $0.13 |
| 2026-12-14 | $0.25 | Amazon Simple Storage Service $0.13 |
| 2026-12-15 | $0.30 | Amazon Athena $0.15 |
| 2026-12-16 | $0.27 | Amazon Simple Storage Service $0.14 |
| 2026-12-17 | $0.28 | Amazon Simple Storage Service $0.14 |
| 2026-12-18 | $0.28 | Amazon Simple Storage Service $0.15 |
| 2026-12-19 | $0.37 | Amazon Simple Storage Service $0.15 |
| 2026-12-20 | $0.60 | AWS Lambda $0.22 |

## S3 by usage type (since the start)

| Usage type | Cost | Quantity |
|---|---:|---:|
| EUC1-Requests-Tier1 | $1.60 | 295,635.0 |
| EUC1-TimedStorage-ByteHrs | $0.70 | 28.7 |
| EUC1-Requests-Tier2 | $0.45 | 1,058,076.0 |

## Bucket sizes

| Bucket | GB now | GB / day |
|---|---:|---:|
| bahn-pulse-athena-results | 0.00 | 0.00 |
| bahn-pulse-bronze | 31.61 | 1.30 |
| bahn-pulse-lakehouse | 47.76 | 2.80 |

## Free tier (this month, AWS forecast)

| Service | Usage type | Forecast | Limit | Forecast / limit |
|---|---|---:|---:|---:|
| AWS Lambda | Lambda-GB-Second | 590,476 Lambda-GB-Second | 400,000 | 148% **over** |
| AmazonCloudWatch | CW:AlarmMonitorUsage | 4 Alarms | 10 | 42% |
| AmazonCloudWatch | CW:MetricMonitorUsage | 3 Metrics | 10 | 26% |
| AWS Glue | Catalog-Request | 102,755 Request | 1,000,000 | 10% |
| AWS Lambda | Request | 31,391 Request | 1,000,000 | 3% |
| AmazonCloudWatch | TimedStorage-ByteHrs | 0 GB-Mo | 5 | 0% |
| CloudWatch Events | EUC1-ScheduledInvocation | 31,381 Invocations | 14,000,000 | 0% |
| AmazonCloudWatch | CW:Requests | 273 Requests | 1,000,000 | 0% |
| AWS Glue | Catalog-Storage | 91 Obj-Month | 1,000,000 | 0% |
| Amazon Simple Queue Service | Requests | 1 Requests | 1,000,000 | 0% |

## Assumptions and levers

- **Projection** = run rate x days left + storage that keeps growing linearly (data added on
  day d is billed for the rest of the plan). Conservative: the run rate still contains
  backfills and development queries, and staging stops growing once its 30-day retention is
  reached.
- **No always-on compute:** Lambda + EventBridge Scheduler, Athena per query, S3. Lambda and
  scheduling are (almost) inside the free tier; S3 and Athena are the bill.
- **S3 requests cost more than S3 storage so far:** the poller writes one object per run and
  part (Tier1 = PUT/LIST, Tier2 = GET, mostly Athena reading bronze).
- **Levers if credits get tight:** staging retention 30 -> 7 days; Iceberg `VACUUM` (expire
  old snapshots of the delete+insert fact tables); S3 lifecycle to Standard-IA for bronze
  older than 30 days; fewer dbt tests per run (each Athena query bills at least 10 MB).
