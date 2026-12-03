# 3. Dagster for lineage and checks, EventBridge for schedules

Status: accepted (2026-11-30), revised 2026-12-01

## Context

The plan was Dagster for everything: software-defined assets, schedules, sensors, checks. Running
Dagster in AWS means an always-on webserver and daemon (EC2 or Fargate), which costs more than the
whole rest of the platform.

## Decision

- **Schedules run on EventBridge Scheduler**: loaders every few minutes, `dbt build` in a Lambda
  once a day.
- **Dagster runs locally** as the lineage and quality view: the eight bronze sources are external
  assets with freshness checks, every dbt model is an asset (`dagster-dbt`), every dbt test is an
  asset check, and an `api_health` check queries the OpenBoards call log in Athena.

## Consequences

- No server to pay for or patch; the pipeline keeps running when the laptop is off.
- Lineage, freshness and quality are still one graph in the Dagster UI.
- Two places define "when": EventBridge (Terraform) runs things, Dagster only observes. If the
  project ran longer or with a team, a hosted Dagster (or Dagster+ serverless) would replace the
  EventBridge dbt schedule.
