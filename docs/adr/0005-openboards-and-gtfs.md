# 5. OpenBoards for realtime, GTFS for the plan

Status: accepted (2026-11-24)

## Context

The DB Timetables API, the usual source for delay data, took no new subscribers from November 2026
and shuts down around mid-2027. Its successor on the DB API Marketplace is OpenBoards (JSON,
departures and arrivals per station, `timeType` PREVIEW = forecast and REAL = actual).

## Decision

- Realtime (forecasts, actuals, cancellations, platforms, messages) from **OpenBoards**, polled in
  three tiers by DB's own station segment.
- Planned schedule from **GTFS** (gtfs.de, DELFI data), so the API budget goes to realtime only.
- GTFS stops are matched to DB stations by position and name, plus a small manual override seed;
  the match is a Business Vault rule because GTFS `stop_id`s change between versions.

## Consequences

- OpenBoards has no publish timestamp: knowledge time is our poll time, with the tier's interval
  as precision. The README says so.
- OpenBoards message ids are not stable, so messages are keyed by a hash of their content.
- Big hubs return more trains than one board holds; those boards are flagged as truncated.
