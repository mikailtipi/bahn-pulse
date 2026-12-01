"""Load all StaDa stations into bronze and regenerate the station tier list.

Usage:
    uv run python -m bahn_pulse.ingestion.stada_stations [--no-bronze]

The Lambda ``bahn-pulse-stada`` (weekly) only writes the bronze snapshot: every snapshot is a
version of sat_station_stada, so dim_station (SCD2) sees station changes. The tier list
(config/station_tiers.csv) stays a deliberate, committed change made with this CLI.
Lambda environment: BRONZE_BUCKET, DB_CLIENT_ID_PARAM, DB_API_KEY_PARAM (SSM parameter names).
"""

from __future__ import annotations

import argparse
import collections
import logging
import os
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

import boto3

from bahn_pulse.clients.db_api import BASE_URL, DbApiClient
from bahn_pulse.ingestion.bronze import bronze_key, write_bronze
from bahn_pulse.settings import DbApiCredentials, bronze_bucket, load_dotenv
from bahn_pulse.stations.stada import STATIONS_PATH, fetch_stations, parse_stations
from bahn_pulse.stations.tiers import assign_tiers, read_overrides, write_tiers_csv

CONFIG_DIR = Path("config")
TIERS_CSV = CONFIG_DIR / "station_tiers.csv"
OVERRIDES_CSV = CONFIG_DIR / "station_tier_overrides.csv"

log = logging.getLogger(__name__)


def fetch_and_store(credentials: DbApiCredentials, *, bucket: str | None) -> list[Any]:
    """Fetch all stations; write the raw response to bronze unless bucket is None."""
    fetched_at = datetime.now(UTC)
    with DbApiClient(credentials) as client:
        body = fetch_stations(client)

    stations = parse_stations(body)  # validate the contract before anything is written
    log.info("Fetched %d stations from StaDa", len(stations))

    if bucket:
        key = bronze_key("stada", "stations", fetched_at)
        write_bronze(
            boto3.client("s3"),
            bucket,
            key,
            body,
            metadata={
                "source-url": BASE_URL + STATIONS_PATH,
                "fetched-at": fetched_at.isoformat(),
                "record-count": str(len(stations)),
            },
        )
        log.info("Wrote s3://%s/%s", bucket, key)
    return stations


def handler(event: dict[str, Any], context: Any) -> dict[str, int]:
    logging.getLogger().setLevel(logging.INFO)
    credentials = DbApiCredentials.from_ssm(
        os.environ["DB_CLIENT_ID_PARAM"], os.environ["DB_API_KEY_PARAM"]
    )
    stations = fetch_and_store(credentials, bucket=bronze_bucket())
    return {"stations": len(stations)}


def run(*, write_to_bronze: bool) -> None:
    stations = fetch_and_store(
        DbApiCredentials.from_env(), bucket=bronze_bucket() if write_to_bronze else None
    )

    rows = assign_tiers(stations, read_overrides(OVERRIDES_CSV))
    write_tiers_csv(rows, TIERS_CSV)
    counts = collections.Counter(r.tier for r in rows)
    log.info(
        "Wrote %s: tier1=%d tier2=%d tier3=%d no_tier=%d",
        TIERS_CSV,
        counts[1],
        counts[2],
        counts[3],
        counts[None],
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--no-bronze", action="store_true", help="skip the S3 write")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    load_dotenv()
    run(write_to_bronze=not args.no_bronze)


if __name__ == "__main__":
    main()
