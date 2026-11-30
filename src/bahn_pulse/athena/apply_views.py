"""Create or replace the readable Athena views over bronze (sql/athena/*.sql, in file order).

The raw tables come from Terraform (infra/terraform/live/athena.tf); the views live in SQL so
they read like SQL and can be reviewed and tested as such.

Usage:
    uv run python -m bahn_pulse.athena.apply_views [--only openboards_events]
"""

from __future__ import annotations

import argparse
import logging
import time
from pathlib import Path
from typing import Any

SQL_DIR = Path("sql/athena")
WORKGROUP = "bahn-pulse"
DATABASE = "bahn_pulse_bronze"

log = logging.getLogger(__name__)


def run_query(athena: Any, sql: str, *, sleep=time.sleep, poll_seconds: float = 1.0) -> dict:
    """Run one statement and wait for it. Raises with Athena's reason if it fails."""
    query_id = athena.start_query_execution(
        QueryString=sql,
        WorkGroup=WORKGROUP,
        QueryExecutionContext={"Database": DATABASE},
    )["QueryExecutionId"]
    while True:
        execution = athena.get_query_execution(QueryExecutionId=query_id)["QueryExecution"]
        state = execution["Status"]["State"]
        if state == "SUCCEEDED":
            return execution
        if state in ("FAILED", "CANCELLED"):
            reason = execution["Status"].get("StateChangeReason", "")
            raise RuntimeError(f"Athena query {query_id} {state}: {reason}")
        sleep(poll_seconds)


def view_files(only: str | None = None) -> list[Path]:
    files = sorted(SQL_DIR.glob("*.sql"))
    if only:
        files = [f for f in files if only in f.stem]
    return files


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--only", help="apply only files whose name contains this text")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")

    import boto3

    from bahn_pulse.settings import load_dotenv

    load_dotenv()
    athena = boto3.client("athena")
    for path in view_files(args.only):
        run_query(athena, path.read_text(encoding="utf-8"))
        log.info("Applied %s", path.name)


if __name__ == "__main__":
    main()
