# 1. Data Vault 2.0 feeding Kimball marts

Status: accepted (2026-11-24)

## Context

The core question needs every version of every forecast, kept forever and loaded from a source
that changes its mind every few minutes. Sources disagree on keys: OpenBoards uses EVA numbers and
`journeyId`, GTFS uses opaque `stop_id`s that change between weekly versions, StaDa uses station
numbers, FaSta equipment numbers. New sources (weather, warnings, elevators) arrived while data
was already being collected. Analysts, and the dashboard, want simple stars.

## Decision

Two layers with different jobs:

- **Raw Vault (Data Vault 2.0)** for integration and history: hubs per business key, links for
  relationships, satellites with a `hashdiff` that get a new row only on change. Insert-only and
  idempotent. `sat_trip_stop_change` is where every forecast version lives.
- **Business Vault** for rules that may change (final delay, forecast error, GTFS matching, DWD
  warning validity), so a rule change is a rebuild, not a reload.
- **Kimball marts** for consumption: conformed dimensions (SCD2 stations and facilities), five facts
  of different types (transaction, bitemporal, accumulating snapshot, periodic snapshot, factless).

`datavault4dbt` does not support Athena, so the vault uses three small macros of our own
(`dbt/macros/dv_loads.sql`: `dv_hub`, `dv_link`, `dv_sat`) plus a load-window log.

## Consequences

- Adding FaSta and DWD warnings later was new hubs and satellites only; nothing existing changed.
- Re-running any load inserts nothing (verified: incremental sat = full recompute).
- More tables and joins than a plain star; the PIT table and the marts hide that from users.
- Business rules are visible and testable in one place instead of spread over facts.
