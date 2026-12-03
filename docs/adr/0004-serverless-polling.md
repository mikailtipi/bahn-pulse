# 4. Lambda + EventBridge for polling, not a server

Status: accepted (2026-11-24)

## Context

OpenBoards must be polled for ~5,400 stations: ~9,600 calls per hour, under DB's limit of
10 requests per second, around the clock for six months. The first design was a small Graviton EC2
instance running one long-lived poller.

## Decision

- One Lambda per tier (arm64, Python 3.12) on EventBridge Scheduler: tier 1 every 2 minutes,
  tier 2 every 10 minutes, tier 3 hourly in 4 shards. Each run has its own token bucket; the tiers'
  rates add up to 8.5 req/s.
- Overlap is prevented by timeouts shorter than the schedule interval, not by reserved concurrency
  (the account's concurrency limit is 10).
- DB keys in SSM Parameter Store, read at cold start.

## Consequences

- No public IPv4 charge, no instance to patch, cost ~$0–3 per month.
- A failed run is just one missed poll; the next one is minutes away (Lambda retries are off).
- Lambda limits shape the code: 15-minute maximum, no `/dev/shm` (the dbt Lambda patches
  multiprocessing to threads), a 50 MB direct upload limit for the package.
