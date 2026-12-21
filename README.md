# Bahn Pulse

**How good is Deutsche Bahn's own delay forecast?** A bitemporal data warehouse for German rail.

Deutsche Bahn shows a delay forecast for every train long before it arrives, and updates it again
and again. Bahn Pulse polls DB's live departure and arrival boards for all ~5,400 passenger
stations, **keeps every forecast version**, and compares each one with what actually happened.
That needs a warehouse that knows two times for every fact: when the train arrived, and when we
knew what about it.

**Dashboard:** <https://mikailtipi.github.io/bahn-pulse/> (static snapshot, rebuilt from the gold tables)

## Results so far (24 Nov – 20 Dec 2026)

24.3 million stop events, 66.7 million forecast versions, 1.08 million trips. Forecast accuracy
below: arrivals at the 432 stations polled every 2 or 10 minutes.

| Forecast shown this long before the actual arrival | Mean absolute error | Late trains (6+ min) still shown as on time |
|---|---:|---:|
| 2 min | 1.2 min | 13 % |
| 15 min | 2.2 min | 32 % |
| 30 min | 3.0 min | 49 % |
| 60 min | 4.2 min | 69 % |
| 90 min | 4.9 min | 81 % |

- **DB's forecast is optimistic at every horizon**: the signed error is negative (−0.9 min at
  2 minutes, −4.6 min at 90 minutes), so it catches up with a delay instead of predicting it.
- Punctuality (DB's definition, < 6 min late, arrivals, 26 full days): S-Bahn 84 %, regional 80 %,
  long distance 52 %.
- Delay hardly recovers between stations: on a sample day only 6 % of trains leaving 6+ minutes
  late arrived on time at the next stop. The rail network page shows where trains lose time
  (Ingolstadt–Treuchtlingen, Dortmund–Herne and Düsseldorf–Leverkusen lead the list, each
  +8 to +9 minutes per train).

## What comes next

Data has been collected around the clock since 24 November 2026, and collection keeps
running over Christmas and New Year. Planned for January 2027:

- **Comparison with DB's official punctuality.** December 2026 is the first complete month in this
  data. The comparison follows as soon as DB publishes its December figure.
- Christmas and New Year: does the forecast get worse when traffic and weather change?
- Forecast error under DWD weather warnings.

## Architecture

![Bahn Pulse architecture and first results](docs/architecture/architecture.png)

```mermaid
flowchart LR
  subgraph Sources
    OB["DB OpenBoards<br/>departures + arrivals<br/>(forecasts, actuals)"]
    ST["DB StaDa + FaSta<br/>stations, elevators"]
    GT["GTFS Germany<br/>planned schedule"]
    WX["Open-Meteo, DWD warnings,<br/>OpenHolidays"]
  end

  subgraph AWS["AWS (Terraform, eu-central-1)"]
    EB["EventBridge Scheduler"] --> L["Lambda loaders<br/>Python 3.12, arm64<br/>token-bucket rate limit"]
    L --> B[("Bronze S3<br/>raw JSON / zip<br/>append-only")]
    EB --> DG["Dagster job 'nightly'<br/>ECS Fargate task, daily<br/>source checks + dbt-athena"]
    B --> DG
    subgraph LH["Lakehouse: Iceberg on S3, Glue catalog, Athena"]
      STG["Staging"] --> RV["Raw Vault<br/>hubs, links, satellites"]
      RV --> BV["Business Vault<br/>delay, forecast error,<br/>PIT, bridge"]
      BV --> M["Kimball marts<br/>5 facts, SCD2 dims,<br/>MetricFlow metrics"]
      M --> G["Gold summaries"]
    end
    DG --> LH
    CW["CloudWatch alarms<br/>SNS e-mail"]
  end

  OB & ST & GT & WX --> L
  G -->|"export CSV"| EV["Evidence.dev<br/>static site"] --> GP["GitHub Pages"]
  GH["GitHub Actions<br/>CI, plan, approved deploy (OIDC)"] -.-> AWS
```

| Layer | What it holds |
|---|---|
| **Bronze** (S3) | Every API response as delivered, partitioned `dt=/hour=`. Never changed, never deleted. ~1.2 GB gzip per day. |
| **Staging** | Parsed JSON, hash keys and hashdiffs (dbt, incremental by bronze hour). Keeps 30 days. |
| **Raw Vault** | Data Vault 2.0, insert-only: hubs (station, trip, train, line, operator, message, facility, GTFS stop), links, satellites. `sat_trip_stop_change` stores a new row whenever DB changes a forecast, platform or status. |
| **Business Vault** | Business rules: final delay per stop, forecast error per version, GTFS ↔ station matching, DWD warning validity, PIT and bridge tables. |
| **Marts** | Kimball star: `fct_stop_event`, `fct_delay_forecast_history` (bitemporal), `fct_trip_lifecycle`, `fct_station_hourly_health`, `fct_cancelled_stop`; SCD2 `dim_station` and `dim_facility`; junk dimensions; MetricFlow semantic layer. |
| **Gold** | Small aggregates exported as CSV for the public dashboard. |

## The bitemporal model

Every stop event has three time axes:

1. **Event time**: when the train arrives or departs (planned, forecast or actual).
2. **Knowledge time**: when we saw that forecast, i.e. the poll time. OpenBoards has no "published at"
   field, so precision equals the poll interval: 2 minutes for the 108 biggest stations, 10 minutes for
   the next 324, 60 minutes for the rest.
3. **Load time**: when the warehouse loaded it.

`fct_delay_forecast_history` has one row per stop event and forecast version, with
`knowledge_valid_from` / `knowledge_valid_to`. "What did DB say about ICE 2857 at Hannover Hbf
30 minutes before it arrived?" is one `WHERE` clause:

```sql
SELECT forecast_delay_min, final_delay_min, forecast_error_min
FROM fct_delay_forecast_history
WHERE hk_trip_stop = :stop
  AND final_event_utc - INTERVAL '30' MINUTE >= knowledge_valid_from
  AND final_event_utc - INTERVAL '30' MINUTE <  knowledge_valid_to;
```

## Honest limits

- **Knowledge time is our poll time**, not DB's publish time (see above).
- **Poll window**: a stop leaves our window once its forecast time is 15 minutes in the past (20 and 60
  minutes for the smaller stations). It comes back when DB moves the forecast; until then the last
  forecast we saw counts as current.
- **Final delay** uses DB's actual time (`timeType = REAL`) when it exists (about 92 % of stops);
  otherwise the last forecast, and the row says so (`final_time_type`).
- **Truncated boards**: very large stations return more trains than one board holds, so their
  S-Bahn and regional window ends earlier than the long-distance one.
- **DB data oddities are kept as delivered**, e.g. about 30 stops a day with an actual time exactly
  2 or 24 hours before the plan. A data-quality test watches their rate.
- **Rail network map**: straight lines between neighbouring stations, not the real track geometry.
- **Weather warnings**: DWD polygons are matched to station coordinates; DWD's altitude limits
  (e.g. "snow above 400 m") are kept but not applied.
- **Official comparison**: our scope (all DB-operated arrivals we see) is close to, but not exactly,
  DB's published punctuality. December 2026 is the first complete month to compare.

## Data quality

About 290 dbt tests, 12 of them written for this project (`dbt/tests/`), run in every daily build:
reconciliation (fact rows = Business Vault rows per day), bitemporal integrity (versions gap-free,
exactly one open version, knowledge ≤ load time), plausibility (including the UTC to
German local time conversion), volume (day vs. same weekday a week earlier) and timeliness.
Dagster runs every dbt test as an asset check, plus freshness checks on each bronze source and an
API-health check on the OpenBoards calls.

## Operations

| What | How |
|---|---|
| Ingestion | 9 Lambda functions on EventBridge Scheduler: OpenBoards tier 1 every 2 min, tier 2 every 10 min, tier 3 hourly in 4 shards (~9,600 calls/h, under DB's 10 req/s), FaSta every 15 min, DWD hourly, Open-Meteo and GTFS daily, StaDa and holidays weekly. |
| Transformation | Dagster job `nightly` in an ECS Fargate task once a day (03:30 UTC): source checks, then `dbt build` with every test as an asset check. The container exits after the run; run history is Dagster's SQLite storage kept in S3 (`scripts/dagster_aws_ui.sh` opens it in a local UI). Incremental everywhere; Iceberg tables. |
| Secrets | DB API keys in SSM Parameter Store (SecureString), created by hand, never in code or Terraform state. |
| CI/CD | GitHub Actions: lint, tests, `dbt parse`, MetricFlow validation, Lambda packages, Dagster image (arm64), Terraform validate on every push; `terraform plan` on pull requests; deploy after CI with a required reviewer, keyless via GitHub OIDC (pushes the image to ECR, then applies). |
| Monitoring | CloudWatch dashboard, 5 alarms (poller stopped, API error rate, Lambda errors, nightly run failed / not run) with e-mail via SNS; custom metrics as EMF log lines (Lambdas) and PutMetricData (Dagster task). |
| Cost | ~$0.28 per day (about $9 a month), paid by AWS Free plan credits ([cost report](docs/cost-report.md), `python -m bahn_pulse.cost.report`). |

## Decisions

Architecture decision records in [`docs/adr/`](docs/adr/):

1. [Data Vault 2.0 feeding Kimball marts](docs/adr/0001-data-vault-and-kimball.md)
2. [Iceberg on S3 with Athena, not a warehouse service](docs/adr/0002-iceberg-and-athena.md)
3. [Dagster runs the nightly build as an ephemeral task](docs/adr/0003-dagster.md)
4. [Lambda + EventBridge for polling, not a server](docs/adr/0004-serverless-polling.md)
5. [OpenBoards for realtime, GTFS for the plan](docs/adr/0005-openboards-and-gtfs.md)
6. [A static dashboard on GitHub Pages](docs/adr/0006-static-dashboard.md)

## Repository

| Path | What |
|---|---|
| `src/bahn_pulse/` | Python: API clients, loaders (`ingestion/`, `openboards/`), dbt Lambda (`transform/`), Dagster definitions and the nightly entrypoint (`orchestration/`), gold export, cost report |
| `dbt/` | dbt project: `models/{staging,raw_vault,business_vault,marts}`, own Data Vault macros (`macros/dv_loads.sql`), tests |
| `infra/terraform/` | `bootstrap/` (state bucket, GitHub OIDC roles), `live/` (buckets, Lambdas, ECS task, schedules, Glue, Athena, alarms), `modules/` |
| `Dockerfile` | The Dagster + dbt image for the nightly task |
| `dashboard/` | Evidence.dev pages and the exported gold CSVs |
| `config/` | Station tiers, manual GTFS matches, seeds (DB official punctuality, disruption events, delay reason groups) |
| `.github/workflows/` | CI, Terraform plan, deploy, GitHub Pages |

## Run it

```bash
uv sync
uv run pre-commit install
uv run pytest
```

With an AWS account and DB API Marketplace keys (OpenBoards, StaDa, FaSta; free plans):

```bash
export AWS_PROFILE=bahn-pulse
cd infra/terraform/live && terraform init && terraform plan
cd dbt && uv run dbt build                          # against Athena
uv run dagster dev -m bahn_pulse.orchestration.definitions   # UI on http://127.0.0.1:3000
scripts/dagster_aws_ui.sh                           # the same UI with the AWS run history
uv run python -m bahn_pulse.export.gold             # gold tables -> dashboard/sources/gold
cd dashboard && npm ci && npm run sources && npm run build
```

## Data sources and licences

| Source | Licence / attribution |
|---|---|
| Deutsche Bahn: OpenBoards, StaDa, FaSta (DB API Marketplace) | DB API Marketplace terms |
| Planned schedule: DELFI e.V. via gtfs.de | CC BY 4.0 (shapes ODbL) |
| Weather: Open-Meteo | CC BY 4.0 |
| Weather warnings: Quelle: Deutscher Wetterdienst | DWD open data; warn area geometry © GeoBasis-DE / BKG |
| Holidays: © OpenHolidays API contributors | ODbL |
| Map tiles: © OpenStreetMap contributors | ODbL |
| Official punctuality: Deutsche Bahn, "Pünktlichkeitswerte" | published figures, entered by hand |

## License

Code: MIT, see [LICENSE](LICENSE). Data keeps the licences above.
