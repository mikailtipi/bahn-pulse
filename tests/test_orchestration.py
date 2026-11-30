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
