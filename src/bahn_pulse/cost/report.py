"""Cost report: what Bahn Pulse costs on AWS, where the money goes, and whether the Free plan
credits last until the account closes.

    uv run python -m bahn_pulse.cost.report            # writes docs/cost-report.md

Run by hand (for example monthly). Cost Explorer bills $0.01 per API request; one report makes
5 requests. Cost Explorer data lags about a day, so the newest day is left out of run rates.
Sources: AWS Free plan state and free tier usage (freetier API), Cost Explorer (usage before
credits), CloudWatch S3 storage metrics, one Athena count of stop events.
"""

from __future__ import annotations

import argparse
import datetime as dt
from collections import defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import Any

PROJECT_START = dt.date(2026, 11, 24)
S3_PRICE_GB_MONTH = 0.0245  # S3 Standard, eu-central-1, first 50 TB
RUN_RATE_DAYS = 7
OUT = Path("docs/cost-report.md")
BUCKET_PREFIXES = ("bahn-pulse-bronze-", "bahn-pulse-lakehouse-", "bahn-pulse-athena-results-")


ASSUMPTIONS = """## Assumptions and levers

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
"""


@dataclass(frozen=True)
class Projection:
    days_left: int
    flat_usd: float  # run rate (compute, requests, current storage) x days left
    storage_growth_usd: float  # storage added from now on, billed for the rest of the plan
    total_usd: float


def project(
    run_rate_usd_per_day: float,
    growth_gb_per_day: float,
    days_left: int,
    price_gb_month: float = S3_PRICE_GB_MONTH,
) -> Projection:
    """Spend until the plan ends. The run rate already pays for today's storage; data added on
    day d is billed for the remaining (days_left - d) days: growth x price/30 x sum(d)."""
    flat = run_rate_usd_per_day * days_left
    growth = growth_gb_per_day * price_gb_month / 30 * days_left * (days_left - 1) / 2
    return Projection(days_left, round(flat, 2), round(growth, 2), round(flat + growth, 2))


def _usd(x: float) -> str:
    return f"${x:,.2f}"


# ------------------------------------------------------------------------------ data access


def cost_by_service(
    ce: Any, start: dt.date, end: dt.date, granularity: str
) -> dict[str, dict[str, float]]:
    """period start -> service -> usage cost (before credits)."""
    out: dict[str, dict[str, float]] = defaultdict(dict)
    response = ce.get_cost_and_usage(
        TimePeriod={"Start": str(start), "End": str(end)},
        Granularity=granularity,
        Metrics=["UnblendedCost"],
        GroupBy=[{"Type": "DIMENSION", "Key": "SERVICE"}],
        Filter={"Dimensions": {"Key": "RECORD_TYPE", "Values": ["Usage"]}},
    )
    for period in response["ResultsByTime"]:
        for group in period["Groups"]:
            out[period["TimePeriod"]["Start"]][group["Keys"][0]] = float(
                group["Metrics"]["UnblendedCost"]["Amount"]
            )
    return out


def credits_applied(ce: Any, start: dt.date, end: dt.date) -> float:
    response = ce.get_cost_and_usage(
        TimePeriod={"Start": str(start), "End": str(end)},
        Granularity="MONTHLY",
        Metrics=["UnblendedCost"],
        Filter={"Dimensions": {"Key": "RECORD_TYPE", "Values": ["Credit"]}},
    )
    return -sum(float(p["Total"]["UnblendedCost"]["Amount"]) for p in response["ResultsByTime"])


def cost_by_usage_type(
    ce: Any, start: dt.date, end: dt.date, service: str
) -> dict[str, tuple[float, float]]:
    response = ce.get_cost_and_usage(
        TimePeriod={"Start": str(start), "End": str(end)},
        Granularity="MONTHLY",
        Metrics=["UnblendedCost", "UsageQuantity"],
        GroupBy=[{"Type": "DIMENSION", "Key": "USAGE_TYPE"}],
        Filter={
            "And": [
                {"Dimensions": {"Key": "RECORD_TYPE", "Values": ["Usage"]}},
                {"Dimensions": {"Key": "SERVICE", "Values": [service]}},
            ]
        },
    )
    out: dict[str, list[float]] = defaultdict(lambda: [0.0, 0.0])
    for period in response["ResultsByTime"]:
        for g in period["Groups"]:
            out[g["Keys"][0]][0] += float(g["Metrics"]["UnblendedCost"]["Amount"])
            out[g["Keys"][0]][1] += float(g["Metrics"]["UsageQuantity"]["Amount"])
    return {k: (v[0], v[1]) for k, v in out.items()}


def bucket_sizes_gb(cw: Any, s3: Any, today: dt.date) -> dict[str, list[tuple[dt.date, float]]]:
    """Daily size per project bucket over the last 10 days (S3 reports once a day)."""
    names = [
        b["Name"] for b in s3.list_buckets()["Buckets"] if b["Name"].startswith(BUCKET_PREFIXES)
    ]
    sizes = {}
    for name in names:
        points = cw.get_metric_statistics(
            Namespace="AWS/S3",
            MetricName="BucketSizeBytes",
            Dimensions=[
                {"Name": "BucketName", "Value": name},
                {"Name": "StorageType", "Value": "StandardStorage"},
            ],
            StartTime=dt.datetime.combine(today - dt.timedelta(days=10), dt.time(), dt.UTC),
            EndTime=dt.datetime.combine(today, dt.time(), dt.UTC),
            Period=86400,
            Statistics=["Average"],
        )["Datapoints"]
        sizes[name] = sorted((p["Timestamp"].date(), p["Average"] / 1e9) for p in points)
    return sizes


def growth_per_day(series: list[tuple[dt.date, float]], today: dt.date | None = None) -> float:
    """GB added per day: slope of the last 4 daily points. A bucket with fewer points was
    filled by a backfill (the lakehouse holds data since PROJECT_START from day one), so its
    size is spread over the days since the project started instead."""
    if not series:
        return 0.0
    if len(series) < 4:
        days = ((today or series[-1][0]) - PROJECT_START).days
        return series[-1][1] / days if days > 0 else 0.0
    (d0, g0), (d1, g1) = series[-4], series[-1]
    return max(0.0, (g1 - g0) / (d1 - d0).days)


def stop_events_per_day(athena: Any, today: dt.date) -> float | None:
    from bahn_pulse.athena.apply_views import run_query

    start, end = today - dt.timedelta(days=RUN_RATE_DAYS + 1), today - dt.timedelta(days=1)
    execution = run_query(
        athena,
        (
            "SELECT count(*) FROM bahn_pulse_marts.fct_stop_event "  # noqa: S608 - dates only
            f"WHERE final_event_utc >= TIMESTAMP '{start} 00:00:00' "
            f"AND final_event_utc < TIMESTAMP '{end} 00:00:00'"
        ),
    )
    rows = athena.get_query_results(QueryExecutionId=execution["QueryExecutionId"])["ResultSet"][
        "Rows"
    ]
    return int(rows[1]["Data"][0]["VarCharValue"]) / RUN_RATE_DAYS if len(rows) > 1 else None


# ------------------------------------------------------------------------------ report


def build_report(session: Any, today: dt.date) -> str:
    ce = session.client("ce", region_name="us-east-1")
    ft = session.client("freetier", region_name="us-east-1")
    plan = ft.get_account_plan_state()
    credits_left = float(plan["accountPlanRemainingCredits"]["amount"])
    plan_end = plan["accountPlanExpirationDate"].date()
    days_left = (plan_end - today).days

    monthly = cost_by_service(ce, PROJECT_START, today, "MONTHLY")
    daily_start = max(PROJECT_START, today - dt.timedelta(days=15))
    daily = cost_by_service(ce, daily_start, today, "DAILY")
    applied = credits_applied(ce, PROJECT_START, today)
    s3_types = cost_by_usage_type(ce, PROJECT_START, today, "Amazon Simple Storage Service")
    free_tier = ft.get_free_tier_usage()["freeTierUsages"]

    sizes = bucket_sizes_gb(session.client("cloudwatch"), session.client("s3"), today)
    growth = sum(growth_per_day(s, today) for s in sizes.values())
    events_per_day = stop_events_per_day(session.client("athena"), today)

    # run rate: last RUN_RATE_DAYS complete days (Cost Explorer lags ~1 day)
    rate_days = [str(today - dt.timedelta(days=i)) for i in range(2, RUN_RATE_DAYS + 2)]
    rate_values = [sum(daily[d].values()) for d in rate_days if d in daily]
    run_rate = sum(rate_values) / len(rate_values) if rate_values else 0.0
    proj = project(run_rate, growth, days_left)
    total_so_far = sum(sum(v.values()) for v in monthly.values())

    services = sorted(
        {s for v in monthly.values() for s in v},
        key=lambda s: -sum(v.get(s, 0) for v in monthly.values()),
    )
    services = [s for s in services if sum(v.get(s, 0) for v in monthly.values()) >= 0.005]
    months = sorted(monthly)

    lines = [
        "# Cost report",
        "",
        f"Generated {today} with `python -m bahn_pulse.cost.report`. "
        "Region eu-central-1, AWS Free plan.",
        "Amounts are usage before credits; the Free plan credits pay all of it.",
        "",
        "## Summary",
        "",
        "| | |",
        "|---|---|",
        f"| Spent since {PROJECT_START} (usage) | {_usd(total_so_far)} |",
        f"| Paid by credits | {_usd(applied)} |",
        f"| Credits left | {_usd(credits_left)} |",
        f"| Plan ends | {plan_end} ({days_left} days) |",
        f"| Run rate (last {RUN_RATE_DAYS} complete days) | {_usd(run_rate)} / day, "
        f"~{_usd(run_rate * 30)} / month |",
        f"| Storage growth (all project buckets) | {growth:.2f} GB / day |",
        f"| Projected spend until the plan ends | {_usd(proj.total_usd)} "
        f"({_usd(proj.flat_usd)} run rate + {_usd(proj.storage_growth_usd)} growing storage) |",
        f"| Credits left after that | {_usd(credits_left - proj.total_usd)} |",
    ]
    if events_per_day:
        lines.append(
            f"| Stop events per day (final, last {RUN_RATE_DAYS} days) | {events_per_day:,.0f} "
            f"(≈ {_usd(run_rate / events_per_day * 1e6)} per million) |"
        )

    lines += [
        "",
        "## Usage by service and month",
        "",
        "| Service | " + " | ".join(m[:7] for m in months) + " |",
        "|---|" + "---:|" * len(months),
    ]
    for s in services:
        lines.append(f"| {s} | " + " | ".join(_usd(monthly[m].get(s, 0)) for m in months) + " |")
    lines.append(
        "| **Total** | "
        + " | ".join(f"**{_usd(sum(monthly[m].values()))}**" for m in months)
        + " |"
    )

    lines += [
        "",
        f"## Daily usage (since {daily_start}; the newest day is incomplete)",
        "",
        "| Day | Total | Top service |",
        "|---|---:|---|",
    ]
    for d in sorted(daily):
        top = max(daily[d].items(), key=lambda kv: kv[1], default=("-", 0))
        lines.append(f"| {d} | {_usd(sum(daily[d].values()))} | {top[0]} {_usd(top[1])} |")

    lines += [
        "",
        "## S3 by usage type (since the start)",
        "",
        "| Usage type | Cost | Quantity |",
        "|---|---:|---:|",
    ]
    for k, (cost, qty) in sorted(s3_types.items(), key=lambda kv: -kv[1][0]):
        if cost >= 0.005:
            lines.append(f"| {k} | {_usd(cost)} | {qty:,.1f} |")

    lines += ["", "## Bucket sizes", "", "| Bucket | GB now | GB / day |", "|---|---:|---:|"]
    for name, series in sorted(sizes.items()):
        label = name.rsplit("-", 1)[0]
        size_now = series[-1][1] if series else 0.0
        lines.append(f"| {label} | {size_now:.2f} | {growth_per_day(series, today):.2f} |")

    lines += [
        "",
        "## Free tier (this month, AWS forecast)",
        "",
        "| Service | Usage type | Forecast | Limit | Forecast / limit |",
        "|---|---|---:|---:|---:|",
    ]
    for u in sorted(free_tier, key=lambda u: -u["forecastedUsageAmount"] / u["limit"]):
        share = u["forecastedUsageAmount"] / u["limit"]
        flag = " **over**" if share > 1 else ""
        lines.append(
            f"| {u['service']} | {u['usageType']} | {u['forecastedUsageAmount']:,.0f} {u['unit']} "
            f"| {u['limit']:,.0f} | {share:.0%}{flag} |"
        )
    lines += ["", ASSUMPTIONS.rstrip()]
    return "\n".join(lines) + "\n"


def main() -> None:
    import boto3

    from bahn_pulse.settings import load_dotenv

    load_dotenv()
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--out", type=Path, default=OUT)
    args = parser.parse_args()
    report = build_report(boto3.Session(region_name="eu-central-1"), dt.datetime.now(dt.UTC).date())
    args.out.write_text(report)
    print(report)


if __name__ == "__main__":
    main()
