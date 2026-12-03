# 6. A static dashboard on GitHub Pages

Status: accepted (2026-12-03)

## Context

The AWS account closes when the Free plan ends (May 2027). The dashboard is public and should
outlive it, cost nothing and never let a visitor run a query that costs money.

## Decision

- dbt builds small **gold** tables (counts and sums only, so every roll-up stays exact).
- `python -m bahn_pulse.export.gold` copies them as CSV into the repository.
- **Evidence.dev** (open-source, npm) builds a static site from the CSVs with DuckDB in the browser;
  a GitHub Actions workflow publishes it on **GitHub Pages**.

## Consequences

- Zero hosting cost and no AWS dependency for visitors; the snapshot survives `terraform destroy`.
- Data is as fresh as the last export, not live. The page states the export date.
- Exported files are kept under 1 MB each (pre-commit limit), which shapes the gold grain.
