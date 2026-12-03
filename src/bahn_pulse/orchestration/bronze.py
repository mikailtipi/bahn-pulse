"""Bronze datasets as Dagster assets.

The loaders run as Lambda functions on EventBridge Scheduler (infra/terraform/live/*.tf), not in
Dagster. Dagster shows them as external assets, so the lineage graph starts at the real sources,
and checks each one for freshness: is the newest bronze file younger than the loader allows?
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import Any

from dagster import (
    AssetCheckResult,
    AssetCheckSeverity,
    AssetKey,
    AssetSpec,
    asset_check,
)


@dataclass(frozen=True)
class BronzeDataset:
    name: str  # asset name; matches the dbt source table where one exists
    prefix: str  # under the bronze bucket, up to dt=
    loader: str
    schedule: str
    max_age: timedelta  # freshness limit for the newest file
    description: str


BRONZE_DATASETS = (
    BronzeDataset(
        "openboards_boards_raw",
        "openboards/boards",
        "bahn-pulse-openboards-tier1/2/3",
        "tier 1 every 2 min, tier 2 every 10 min, tier 3 hourly (4 shards)",
        timedelta(minutes=10),
        "DB OpenBoards departures and arrivals: every forecast version, one line per API call.",
    ),
    BronzeDataset(
        "openmeteo_hourly_raw",
        "openmeteo/hourly",
        "bahn-pulse-openmeteo",
        "daily 02:30 UTC (previous day)",
        timedelta(hours=30),
        "Open-Meteo hourly weather per 0.05 degree grid cell.",
    ),
    BronzeDataset(
        "holidays_school_raw",
        "openholidays/school_holidays",
        "bahn-pulse-holidays",
        "Mondays 04:00 UTC",
        timedelta(days=8),
        "OpenHolidays school holidays snapshot.",
    ),
    BronzeDataset(
        "holidays_public_raw",
        "openholidays/public_holidays",
        "bahn-pulse-holidays",
        "Mondays 04:00 UTC",
        timedelta(days=8),
        "OpenHolidays public holidays snapshot.",
    ),
    BronzeDataset(
        "stada_stations_raw",
        "stada/stations",
        "bahn-pulse-stada",
        "Mondays 04:15 UTC",
        timedelta(days=8),
        "DB StaDa station master data.",
    ),
    BronzeDataset(
        "fasta_facilities_raw",
        "fasta/facilities",
        "bahn-pulse-fasta",
        "every 15 min",
        timedelta(minutes=45),
        "DB FaSta status of every elevator and escalator.",
    ),
    BronzeDataset(
        "gtfs_fv_free",
        "gtfs/fv_free",
        "bahn-pulse-gtfs",
        "daily 05:30 UTC check, new version about weekly",
        timedelta(days=10),
        "gtfs.de long-distance rail schedule (zip, one per feed version).",
    ),
    BronzeDataset(
        "gtfs_rv_free",
        "gtfs/rv_free",
        "bahn-pulse-gtfs",
        "daily 05:30 UTC check, new version about weekly",
        timedelta(days=10),
        "gtfs.de regional rail schedule (zip, one per feed version).",
    ),
    BronzeDataset(
        "dwd_warnings_diff",
        "dwd/warnings_diff",
        "bahn-pulse-dwd-warnings",
        "hourly",
        timedelta(hours=3),
        "DWD CAP weather warning changes (zip packages).",
    ),
)


def asset_key(dataset: BronzeDataset) -> AssetKey:
    return AssetKey(["bronze", dataset.name])  # same key dagster-dbt gives the dbt source


bronze_assets = [
    AssetSpec(
        key=asset_key(d),
        description=d.description,
        group_name="bronze",
        kinds={"s3", "lambda"},
        metadata={"loader": d.loader, "schedule": d.schedule, "s3_prefix": d.prefix},
    )
    for d in BRONZE_DATASETS
]


def newest_object_time(s3: Any, bucket: str, prefix: str, now: datetime) -> datetime | None:
    """Last-modified time of the newest object, looking at today's and the previous days'
    partitions only (dt=YYYY-MM-DD), so the check never lists the whole history."""
    for days_back in range(0, 40):
        day = (now - timedelta(days=days_back)).date()
        paginator = s3.get_paginator("list_objects_v2")
        newest = None
        for page in paginator.paginate(Bucket=bucket, Prefix=f"{prefix}/dt={day:%Y-%m-%d}/"):
            for obj in page.get("Contents", []):
                if newest is None or obj["LastModified"] > newest:
                    newest = obj["LastModified"]
        if newest is not None:
            return newest
    return None


def freshness_result(
    dataset: BronzeDataset, newest: datetime | None, now: datetime
) -> AssetCheckResult:
    if newest is None:
        return AssetCheckResult(passed=False, metadata={"newest_file": "none in 40 days"})
    age = now - newest
    return AssetCheckResult(
        passed=age <= dataset.max_age,
        severity=AssetCheckSeverity.ERROR
        if dataset.max_age < timedelta(days=1)
        else AssetCheckSeverity.WARN,
        metadata={
            "newest_file_utc": newest.astimezone(UTC).isoformat(timespec="seconds"),
            "age_minutes": round(age.total_seconds() / 60, 1),
            "max_age_minutes": dataset.max_age.total_seconds() / 60,
        },
    )


def _freshness_check(dataset: BronzeDataset):
    @asset_check(
        asset=asset_key(dataset),
        name="fresh",
        description=f"Newest bronze file is at most {dataset.max_age} old ({dataset.schedule}).",
    )
    def check() -> AssetCheckResult:
        import boto3

        from bahn_pulse.settings import bronze_bucket

        now = datetime.now(UTC)
        newest = newest_object_time(boto3.client("s3"), bronze_bucket(), dataset.prefix, now)
        return freshness_result(dataset, newest, now)

    return check


bronze_freshness_checks = [_freshness_check(d) for d in BRONZE_DATASETS]
