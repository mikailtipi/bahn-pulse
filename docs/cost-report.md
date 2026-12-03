# Cost report

Generated 2026-12-03 with `python -m bahn_pulse.cost.report`. Region eu-central-1, AWS Free plan.
Amounts are usage before credits; the Free plan credits pay all of it.

## Summary

| | |
|---|---|
| Spent since 2026-11-24 (usage) | $1.11 |
| Paid by credits | $1.11 |
| Credits left | $138.89 |
| Plan ends | 2027-05-24 (172 days) |
| Run rate (last 7 complete days) | $0.13 / day, ~$3.81 / month |
| Storage growth (all project buckets) | 2.34 GB / day |
| Projected spend until the plan ends | $49.93 ($21.82 run rate + $28.11 growing storage) |
| Credits left after that | $88.96 |
| Stop events per day (final, last 7 days) | 909,631 (≈ $0.14 per million) |

## Usage by service and month

| Service | 2026-11 | 2026-12 |
|---|---:|---:|
| Amazon Athena | $0.05 | $0.59 |
| Amazon Simple Storage Service | $0.19 | $0.27 |
| **Total** | **$0.24** | **$0.87** |

## Daily usage (since 2026-11-24; the newest day is incomplete)

| Day | Total | Top service |
|---|---:|---|
| 2026-11-24 | $0.01 | Amazon Simple Storage Service $0.01 |
| 2026-11-25 | $0.02 | Amazon Simple Storage Service $0.02 |
| 2026-11-26 | $0.02 | Amazon Simple Storage Service $0.02 |
| 2026-11-27 | $0.02 | Amazon Simple Storage Service $0.02 |
| 2026-11-28 | $0.02 | Amazon Simple Storage Service $0.02 |
| 2026-11-29 | $0.02 | Amazon Simple Storage Service $0.02 |
| 2026-11-30 | $0.13 | Amazon Simple Storage Service $0.08 |
| 2026-12-01 | $0.65 | Amazon Athena $0.46 |
| 2026-12-02 | $0.21 | Amazon Athena $0.13 |

## S3 by usage type (since the start)

| Usage type | Cost | Quantity |
|---|---:|---:|
| EUC1-Requests-Tier1 | $0.32 | 59,104.0 |
| EUC1-Requests-Tier2 | $0.10 | 242,477.0 |
| EUC1-TimedStorage-ByteHrs | $0.04 | 1.5 |

## Bucket sizes

| Bucket | GB now | GB / day |
|---|---:|---:|
| bahn-pulse-athena-results | 0.00 | 0.00 |
| bahn-pulse-bronze | 9.22 | 1.23 |
| bahn-pulse-lakehouse | 9.97 | 1.11 |

## Free tier (this month, AWS forecast)

| Service | Usage type | Forecast | Limit | Forecast / limit |
|---|---|---:|---:|---:|
| AWS Lambda | Lambda-GB-Second | 428,534 Lambda-GB-Second | 400,000 | 107% **over** |
| AmazonCloudWatch | DashboardsUsageHour-Basic | 1 Dashboards | 3 | 20% |
| AWS Glue | Catalog-Request | 139,045 Request | 1,000,000 | 14% |
| AWS Lambda | Request | 18,858 Request | 1,000,000 | 2% |
| AmazonCloudWatch | DataProcessing-Bytes | 0 GB | 5 | 1% |
| CloudWatch Events | EUC1-ScheduledInvocation | 18,703 Invocations | 14,000,000 | 0% |
| AmazonCloudWatch | TimedStorage-ByteHrs | 0 GB-Mo | 5 | 0% |
| AmazonCloudWatch | CW:Requests | 424 Requests | 1,000,000 | 0% |
| AWS Glue | Catalog-Storage | 37 Obj-Month | 1,000,000 | 0% |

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
