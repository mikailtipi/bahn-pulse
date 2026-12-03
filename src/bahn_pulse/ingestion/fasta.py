"""Load the status of every DB elevator and escalator (FaSta API v2) into bronze.

Usage:
    uv run python -m bahn_pulse.ingestion.fasta [--local DIR]

One call returns all facilities (~3,800, ~1 MB JSON). The Lambda ``bahn-pulse-fasta`` runs
every 15 minutes, so the status history (sat_facility_status) has 15-minute knowledge-time
precision. Each poll is one bronze object holding one JSON line:
``{"polled_at": ..., "http_status": 200, "facility_count": n, "response": [...]}``.
Lambda environment: BRONZE_BUCKET, DB_CLIENT_ID_PARAM, DB_API_KEY_PARAM (SSM parameter names).
"""

from __future__ import annotations

import argparse
import json
import logging
import os
from datetime import UTC, datetime
from pathlib import Path
from typing import Any, Literal

import boto3
from pydantic import BaseModel, ConfigDict, Field

from bahn_pulse.clients.db_api import BASE_URL, DbApiClient
from bahn_pulse.ingestion.bronze import bronze_key, write_bronze
from bahn_pulse.settings import DbApiCredentials, bronze_bucket, load_dotenv

FACILITIES_PATH = "/fasta/v2/facilities"
# A full response has ~3,800 facilities; far fewer means a broken or partial answer.
MIN_FACILITIES = 1000

log = logging.getLogger(__name__)


class Facility(BaseModel):
    """The fields we rely on (contract). Everything else stays in bronze untouched."""

    model_config = ConfigDict(extra="ignore", frozen=True)

    equipment_number: int = Field(alias="equipmentnumber")
    type: Literal["ELEVATOR", "ESCALATOR"]
    state: Literal["ACTIVE", "INACTIVE", "UNKNOWN"]
    station_number: int | None = Field(default=None, alias="stationnumber")
    description: str | None = None
    state_explanation: str | None = Field(default=None, alias="stateExplanation")
    lon: float | None = Field(default=None, alias="geocoordX")
    lat: float | None = Field(default=None, alias="geocoordY")


def parse_facilities(body: Any) -> list[Facility]:
    if not isinstance(body, list):
        raise ValueError(f"FaSta response is not a list: {type(body).__name__}")
    facilities = [Facility.model_validate(item) for item in body]
    if len(facilities) < MIN_FACILITIES:
        raise ValueError(f"FaSta returned only {len(facilities)} facilities")
    return facilities


def bronze_record(body: list[Any], polled_at: datetime, http_status: int) -> bytes:
    record = {
        "polled_at": polled_at.isoformat(),
        "http_status": http_status,
        "facility_count": len(body),
        "response": body,
    }
    return (json.dumps(record, ensure_ascii=False, separators=(",", ":")) + "\n").encode()


def fetch_and_store(
    credentials: DbApiCredentials, *, bucket: str | None, local_dir: Path | None = None
) -> list[Facility]:
    polled_at = datetime.now(UTC)
    with DbApiClient(credentials) as client:
        response = client.get(FACILITIES_PATH)
    body = response.json()
    facilities = parse_facilities(body)  # validate the contract before anything is written
    data = bronze_record(body, polled_at, response.status_code)
    key = bronze_key("fasta", "facilities", polled_at)

    if local_dir:
        path = local_dir / key.removesuffix(".gz")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        log.info("Wrote %s", path)
    if bucket:
        write_bronze(
            boto3.client("s3"),
            bucket,
            key,
            data,
            metadata={
                "source-url": BASE_URL + FACILITIES_PATH,
                "fetched-at": polled_at.isoformat(),
                "record-count": str(len(facilities)),
            },
        )
        log.info("Wrote s3://%s/%s", bucket, key)

    inactive = sum(f.state == "INACTIVE" for f in facilities)
    log.info("result=ok facilities=%d inactive=%d", len(facilities), inactive)
    return facilities


def handler(event: dict[str, Any], context: Any) -> dict[str, int]:
    logging.getLogger().setLevel(logging.INFO)
    credentials = DbApiCredentials.from_ssm(
        os.environ["DB_CLIENT_ID_PARAM"], os.environ["DB_API_KEY_PARAM"]
    )
    facilities = fetch_and_store(credentials, bucket=bronze_bucket())
    return {"facilities": len(facilities)}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--local", type=Path, help="write to this folder instead of S3")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    load_dotenv()
    fetch_and_store(
        DbApiCredentials.from_env(),
        bucket=None if args.local else bronze_bucket(),
        local_dir=args.local,
    )


if __name__ == "__main__":
    main()
