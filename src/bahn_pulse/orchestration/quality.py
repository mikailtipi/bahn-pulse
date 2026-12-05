"""Data quality checks that dbt tests cannot express: the health of the source itself.

dbt tests check the warehouse (dagster-dbt turns each into an asset check on its model).
This module checks what the OpenBoards poller got from DB's API, from the bronze call log
(Athena view bahn_pulse_bronze.openboards_calls): did every tier poll in every recent hour,
and how many calls failed or came back truncated?
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import Any

from dagster import AssetCheckResult, AssetCheckSeverity, MetadataValue, asset_check

from bahn_pulse.orchestration.bronze import BRONZE_DATASETS, asset_key

HOURS = 3  # full UTC hours checked, ending with the last complete one
MAX_FAILED_SHARE = 0.02  # tier 1 lost 97 % of calls in the 2026-11-26 API outage; 0-0.1 % is normal
# Calls per hour depend on traffic: crowded station groups get truncated boards and are split
# into more calls by day. Measured: tier 1 always 6,480; tier 2 ~1,300 at night, ~1,750 by day;
# tier 3 ~1,000 at night, ~2,040 by day. The check runs at 03:30 UTC on night hours, so the
# minimums sit below the night level; an outage shows as ~0 calls or as failed calls.
MIN_CALLS_PER_HOUR = {1: 5000, 2: 1000, 3: 800}
OPENBOARDS = next(d for d in BRONZE_DATASETS if d.name == "openboards_boards_raw")


@dataclass(frozen=True)
class TierHour:
    tier: int
    hour_utc: datetime
    calls: int
    failed: int
    truncated: int


def checked_hours(now: datetime, hours: int = HOURS) -> list[datetime]:
    last_full = now.replace(minute=0, second=0, microsecond=0) - timedelta(hours=1)
    return [last_full - timedelta(hours=i) for i in range(hours - 1, -1, -1)]


def calls_sql(hours: list[datetime]) -> str:
    """Calls per tier and hour. Partition filters on dt and hour (varchar) keep the scan small."""
    partitions = " OR ".join(f"(dt = '{h:%Y-%m-%d}' AND hour = '{h:%H}')" for h in hours)
    # values are formatted datetimes, never user input
    return f"""
SELECT
    tier,
    date_trunc('hour', polled_at_utc) AS hour_utc,
    count(*) AS calls,
    count_if(http_status IS NULL OR http_status <> 200) AS failed,
    count_if(cardinality(truncated_transport_types) > 0) AS truncated
FROM openboards_calls
WHERE ({partitions})
GROUP BY 1, 2
"""  # noqa: S608


def api_health_result(rows: list[TierHour], hours: list[datetime]) -> AssetCheckResult:
    by_key = {(r.tier, r.hour_utc): r for r in rows}
    problems = []
    for tier, min_calls in MIN_CALLS_PER_HOUR.items():
        for hour in hours:
            r = by_key.get((tier, hour.replace(tzinfo=None)))
            label = f"tier {tier} {hour:%Y-%m-%d %H}:00"
            if r is None or r.calls < min_calls:
                problems.append(f"{label}: {r.calls if r else 0} calls (< {min_calls})")
            elif r.failed / r.calls > MAX_FAILED_SHARE:
                problems.append(f"{label}: {r.failed} of {r.calls} calls failed")
    calls = sum(r.calls for r in rows)
    return AssetCheckResult(
        passed=not problems,
        severity=AssetCheckSeverity.ERROR,
        metadata={
            "hours_utc": f"{hours[0]:%Y-%m-%d %H}:00 to {hours[-1]:%H}:59",
            "calls": calls,
            "failed": sum(r.failed for r in rows),
            "truncated_share": round(sum(r.truncated for r in rows) / calls, 4) if calls else 0.0,
            "problems": MetadataValue.md("\n".join(f"- {p}" for p in problems) or "none"),
        },
    )


def _rows_from_athena(athena: Any, execution_id: str) -> list[TierHour]:
    rows = []
    for page in athena.get_paginator("get_query_results").paginate(QueryExecutionId=execution_id):
        for row in page["ResultSet"]["Rows"]:
            values = [c.get("VarCharValue") for c in row["Data"]]
            if values[0] == "tier":  # header
                continue
            rows.append(
                TierHour(
                    tier=int(values[0]),
                    hour_utc=datetime.fromisoformat(values[1][:19]),
                    calls=int(values[2]),
                    failed=int(values[3]),
                    truncated=int(values[4]),
                )
            )
    return rows


@asset_check(
    asset=asset_key(OPENBOARDS),
    name="api_health",
    description=(
        f"Every tier polled in each of the last {HOURS} full hours (minimum calls per hour) and at "
        f"most {MAX_FAILED_SHARE:.0%} of calls failed. Reads the bronze call log with Athena."
    ),
)
def openboards_api_health() -> AssetCheckResult:
    import boto3

    from bahn_pulse.athena.apply_views import run_query

    hours = checked_hours(datetime.now(UTC))
    athena = boto3.client("athena")
    execution = run_query(athena, calls_sql(hours))
    return api_health_result(_rows_from_athena(athena, execution["QueryExecutionId"]), hours)


quality_checks = [openboards_api_health]
