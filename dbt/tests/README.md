# Singular data tests

Grouped by quality dimension. Generic tests (unique, not_null, relationships, ...) live next to
the models in `models/**/_*.yml`. Every test reads a bounded window (mostly the last 3 days), so
the daily `dbt build` in Lambda stays cheap on Athena (each query bills at least 10 MB).

| Folder | Question |
|---|---|
| `reconciliation/` | Does each layer hold exactly the rows of the layer below it? |
| `bitemporal/` | Are the knowledge-time intervals of forecast versions gap-free and non-overlapping? |
| `plausibility/` | Are values within physical limits? Rates of source anomalies, not single rows. |
| `volume/` | Did a day or a station suddenly lose data (poller outage, truncated boards)? |
| `timeliness/` | Are manual seeds kept up to date? |

Severity: `error` = our pipeline is wrong; `warn` = the source looks odd or a manual step is due.
In Dagster every test becomes an asset check on its model (dagster-dbt).
