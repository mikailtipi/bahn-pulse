# 3. Dagster runs the nightly build as an ephemeral task; EventBridge starts things

Status: accepted (2026-11-30), revised 2026-12-01 and 2026-12-03

## Context

The plan was Dagster for everything: software-defined assets, schedules, sensors, checks. Running
Dagster in AWS the usual way means an always-on webserver and daemon (EC2 or Fargate) plus a
Postgres database, which costs more than the whole rest of the platform (~$15–30/month against a
total of ~$4/month). Until 2026-12-03 Dagster therefore ran only locally, as a lineage view, while
a Lambda ran `dbt build` on its own schedule.

## Decision

- **Loaders stay on EventBridge Scheduler + Lambda**: they run every 2 to 60 minutes and need no
  orchestration beyond a clock.
- **The nightly build is a Dagster job in AWS**: EventBridge Scheduler starts one ECS Fargate task
  (arm64, 1 vCPU, 2 GB) at 03:30 UTC. The container runs the job `nightly` in-process and exits:
  freshness checks on the eight bronze sources, the `api_health` check on the OpenBoards call log,
  then `dbt build` (via `dagster-dbt`) with every dbt test as an asset check.
- **Run history without a database**: Dagster's SQLite storage is copied from S3 before the run and
  back after it. `scripts/dagster_aws_ui.sh` opens that history in a local Dagster UI. The UI is
  never exposed publicly (it has no login).
- The dbt Lambda stays for seed reloads after a deploy and for manual runs.

## Consequences

- ~$0.5/month instead of ~$15–30; nothing runs between nights.
- One orchestrator for the transformation: Dagster decides what runs and records runs, asset
  materializations and check results; CloudWatch alarms watch the metrics it writes.
- EventBridge, not the Dagster daemon, is the clock, so Dagster schedules and sensors are not used.
  Run history in SQLite on S3 works for one run at a time only; the 03:30 schedule and the 15-minute
  gap to manual runs keep it that way. With a team or longer life, Dagster+ serverless or a small
  always-on deployment with Postgres would replace both.
