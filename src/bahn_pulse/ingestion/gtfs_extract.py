"""Make GTFS queryable: unpack each stored feed version into one gzip JSON-lines file per table.

Bronze keeps the original zip (gtfs/<feed>/dt=/hour=/...zip). Athena cannot read zips, so each
GTFS text file is rewritten next to it as JSON lines:

    gtfs_files/<table>/feed=<feed>/dt=<version date>/<table>_<feed>_<version>.jsonl.gz

JSON lines because they are read by column name: gtfs.de orders columns differently from the
spec (stops.txt starts with stop_name), and the order could change between versions. All values
stay strings, exactly as in the feed; typing happens in dbt staging.

Idempotent: a version whose files exist is skipped, so the daily GTFS Lambda also fills in any
version that is in bronze but not yet extracted.

Usage:
    uv run python -m bahn_pulse.ingestion.gtfs_extract
"""

from __future__ import annotations

import csv
import gzip
import io
import json
import logging
import re
import zipfile
from typing import Any

log = logging.getLogger(__name__)

TABLES = (
    "agency",
    "stops",
    "routes",
    "trips",
    "stop_times",
    "calendar",
    "calendar_dates",
    "feed_info",
)
ZIP_KEY_RE = re.compile(
    r"^gtfs/(?P<feed>[a-z_]+)/dt=(?P<dt>\d{4}-\d{2}-\d{2})/hour=\d{2}/"
    r"gtfs_(?P=feed)_(?P<version>\d{8}T\d{6}Z)\.zip$"
)


def table_key(table: str, feed: str, dt: str, version: str) -> str:
    return f"gtfs_files/{table}/feed={feed}/dt={dt}/{table}_{feed}_{version}.jsonl.gz"


def to_json_lines(z: zipfile.ZipFile, name: str) -> tuple[bytes, int]:
    """One GTFS text file as gzip JSON lines (column name -> string value)."""
    out = io.BytesIO()
    rows = 0
    with (
        z.open(name) as raw,
        gzip.GzipFile(fileobj=out, mode="wb", mtime=0) as gz,
    ):
        for row in csv.DictReader(io.TextIOWrapper(raw, "utf-8-sig", newline="")):
            gz.write(json.dumps(row, ensure_ascii=False, separators=(",", ":")).encode() + b"\n")
            rows += 1
    return out.getvalue(), rows


def extract_zip(body: bytes, feed: str, dt: str, version: str) -> dict[str, tuple[bytes, int]]:
    """All known tables of one feed version: {key: (gzip JSON lines, row count)}."""
    files = {}
    with zipfile.ZipFile(io.BytesIO(body)) as z:
        names = set(z.namelist())
        for table in TABLES:
            if f"{table}.txt" in names:
                files[table_key(table, feed, dt, version)] = to_json_lines(z, f"{table}.txt")
    return files


def _exists(s3: Any, bucket: str, key: str) -> bool:
    from botocore.exceptions import ClientError

    try:
        s3.head_object(Bucket=bucket, Key=key)
    except ClientError as e:
        if e.response["Error"]["Code"] in ("404", "NoSuchKey", "NotFound"):
            return False
        raise
    return True


def extract_missing(s3: Any, bucket: str) -> list[str]:
    """Extract every GTFS zip in bronze that has no extracted files yet. Returns zip keys done."""
    done = []
    for page in s3.get_paginator("list_objects_v2").paginate(Bucket=bucket, Prefix="gtfs/"):
        for obj in page.get("Contents", []):
            m = ZIP_KEY_RE.match(obj["Key"])
            if not m:
                continue
            feed, dt, version = m["feed"], m["dt"], m["version"]
            # stops is written last, so it marks a complete extraction
            if _exists(s3, bucket, table_key("stops", feed, dt, version)):
                continue
            body = s3.get_object(Bucket=bucket, Key=obj["Key"])["Body"].read()
            files = extract_zip(body, feed, dt, version)
            for key in sorted(files, key=lambda k: "/stops/" in k):  # stops last
                data, rows = files[key]
                s3.put_object(
                    Bucket=bucket,
                    Key=key,
                    Body=data,
                    ContentType="application/x-ndjson",
                    ContentEncoding="gzip",
                    Metadata={"source-zip": obj["Key"], "rows": str(rows)},
                )
            log.info(
                "Extracted %s: %s",
                obj["Key"],
                {k.split("/")[1]: rows for k, (_, rows) in files.items()},
            )
            done.append(obj["Key"])
    return done


def main() -> None:
    import boto3

    from bahn_pulse.settings import bronze_bucket, load_dotenv

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    load_dotenv()
    done = extract_missing(boto3.client("s3"), bronze_bucket())
    log.info("extracted %d feed versions", len(done))


if __name__ == "__main__":
    main()
