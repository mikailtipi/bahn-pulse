"""Export the gold tables for the public dashboard.

    uv run python -m bahn_pulse.export.gold      # writes dashboard/sources/gold/*.csv

The dashboard (Evidence.dev, dashboard/) is a static site with no AWS access: it is built from
these CSV files, which are committed, so the published snapshot outlives the AWS account.
Each table is a SELECT * in Athena (a few MB); Athena writes the result as CSV to the results
bucket and we copy it as it is.
"""

from __future__ import annotations

import argparse
import csv
import datetime as dt
import logging
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

from bahn_pulse.athena.apply_views import run_query

OUT_DIR = Path("dashboard/sources/gold")
DATABASE = "bahn_pulse_marts"
TABLES = (
    "gold_forecast_horizon",
    "gold_daily_punctuality",
    "gold_hourly_profile",
    "gold_station_summary",
    "gold_delay_reasons",
    "gold_weather_impact",
    "agg_punctuality_vs_official",
)

log = logging.getLogger(__name__)


def s3_location(uri: str) -> tuple[str, str]:
    parsed = urlparse(uri)
    return parsed.netloc, parsed.path.lstrip("/")


def export_table(athena: Any, s3: Any, table: str, out_dir: Path) -> int:
    execution = run_query(athena, f"SELECT * FROM {DATABASE}.{table}")  # noqa: S608 - fixed names
    bucket, key = s3_location(execution["ResultConfiguration"]["OutputLocation"])
    body = s3.get_object(Bucket=bucket, Key=key)["Body"].read()
    path = out_dir / f"{table}.csv"
    path.write_bytes(body)
    rows = body.count(b"\n") - 1
    log.info("%s: %d rows, %d KB", table, rows, len(body) // 1024)
    return rows


def write_export_info(out_dir: Path, rows: dict[str, int], now: dt.datetime) -> None:
    with (out_dir / "export_info.csv").open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["exported_at_utc", "table_name", "row_count"])
        for table, n in rows.items():
            writer.writerow([now.strftime("%Y-%m-%d %H:%M:%S"), table, n])


def main() -> None:
    import boto3

    from bahn_pulse.settings import load_dotenv

    load_dotenv()
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--out", type=Path, default=OUT_DIR)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    athena, s3 = boto3.client("athena"), boto3.client("s3")
    rows = {t: export_table(athena, s3, t, args.out) for t in TABLES}
    write_export_info(args.out, rows, dt.datetime.now(dt.UTC))


if __name__ == "__main__":
    main()
