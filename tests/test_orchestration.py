from datetime import UTC, datetime, timedelta

from bahn_pulse.orchestration.bronze import (
    BRONZE_DATASETS,
    freshness_result,
    newest_object_time,
)

NOW = datetime(2026, 11, 30, 12, 0, tzinfo=UTC)
OPENBOARDS = next(d for d in BRONZE_DATASETS if d.name == "openboards_boards_raw")


class FakeS3:
    def __init__(self, objects: dict[str, datetime]) -> None:
        self.objects = objects
        self.prefixes: list[str] = []

    def get_paginator(self, name: str):
        s3 = self

        class Paginator:
            def paginate(self, Bucket: str, Prefix: str):
                s3.prefixes.append(Prefix)
                yield {
                    "Contents": [
                        {"Key": k, "LastModified": t}
                        for k, t in s3.objects.items()
                        if k.startswith(Prefix)
                    ]
                }

        return Paginator()


def test_newest_object_time_walks_back_day_by_day():
    s3 = FakeS3(
        {
            "openboards/boards/dt=2026-11-28/hour=10/a": NOW - timedelta(days=2, hours=2),
            "openboards/boards/dt=2026-11-28/hour=11/b": NOW - timedelta(days=2, hours=1),
        }
    )
    newest = newest_object_time(s3, "b", "openboards/boards", NOW)
    assert newest == NOW - timedelta(days=2, hours=1)
    assert s3.prefixes == [
        "openboards/boards/dt=2026-11-30/",
        "openboards/boards/dt=2026-11-29/",
        "openboards/boards/dt=2026-11-28/",
    ]


def test_freshness_result_passes_and_fails_on_age():
    assert freshness_result(OPENBOARDS, NOW - timedelta(minutes=3), NOW).passed
    stale = freshness_result(OPENBOARDS, NOW - timedelta(minutes=30), NOW)
    assert not stale.passed
    assert stale.metadata["age_minutes"].value == 30.0
    assert not freshness_result(OPENBOARDS, None, NOW).passed


# --- OpenBoards API health -------------------------------------------------------------------

from bahn_pulse.orchestration.quality import (  # noqa: E402
    TierHour,
    api_health_result,
    calls_sql,
    checked_hours,
)

HOURS = checked_hours(NOW)


def _healthy_rows() -> list[TierHour]:
    calls = {1: 6500, 2: 1750, 3: 2040}
    return [
        TierHour(tier, h.replace(tzinfo=None), calls[tier], failed=3, truncated=20)
        for tier in calls
        for h in HOURS
    ]


def test_checked_hours_are_the_last_full_hours():
    assert [h.hour for h in HOURS] == [9, 10, 11]


def test_calls_sql_filters_partitions():
    sql = calls_sql(HOURS)
    assert "(dt = '2026-11-30' AND hour = '09')" in sql
    assert "hour = '11'" in sql
    assert "hour = '12'" not in sql


def test_api_health_passes_on_normal_hours():
    result = api_health_result(_healthy_rows(), HOURS)
    assert result.passed
    assert result.metadata["calls"].value == 3 * (6500 + 1750 + 2040)


def test_api_health_fails_on_outage_and_missing_tier():
    rows = _healthy_rows()
    rows[0] = TierHour(1, rows[0].hour_utc, 216, failed=210, truncated=0)  # outage: few calls
    rows[1] = TierHour(1, rows[1].hour_utc, 6500, failed=500, truncated=0)  # 7.7 % failed
    rows = [r for r in rows if not (r.tier == 3 and r.hour_utc == rows[-1].hour_utc)]
    result = api_health_result(rows, HOURS)
    assert not result.passed
    problems = result.metadata["problems"].value
    assert "216 calls" in problems
    assert "500 of 6500" in problems
    assert "tier 3" in problems
