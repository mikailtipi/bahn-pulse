# 2. Iceberg on S3 with Athena, not a warehouse service

Status: accepted (2026-11-24)

## Context

Volume: ~10 million polled rows and ~2.4 million forecast versions per day, ~1.2 GB gzip of raw
JSON. The AWS account runs on Free plan credits for six months and must stay in single-digit to
low two-digit euros per month. The warehouse is used once a day by dbt and occasionally by hand.

## Decision

- Raw data stays as files in S3 (bronze), read by Athena through Glue tables with partition
  projection.
- Every dbt model is an **Apache Iceberg** table (Parquet) in a second bucket, catalogued in Glue
  and queried with **Athena** (pay per TB scanned).
- No Redshift, Snowflake or always-on cluster. No Spark or Kafka: the volume does not need them.

## Consequences

- Cost follows use: ~$0.6–1 per month for Athena, the rest is S3 storage.
- Iceberg gives what plain Hive tables cannot: `DELETE`, `MERGE`, partition evolution and safe
  re-runs of incremental models.
- Athena quirks shape the SQL: CTEs are re-scanned per reference, a 10 MB minimum per query makes
  many small queries expensive, views cannot hold `timestamp with time zone`. These are documented
  in the code where they matter.
- Fact loads use delete-and-insert over a 48 h window instead of `MERGE`, because dbt-athena cannot
  pass runtime predicates and a `MERGE` would scan the whole target.
