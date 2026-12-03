"""Run the Dagster job `nightly` once, in AWS (ECS Fargate task bahn-pulse-dagster, 03:30 UTC).

The container lives for one run: EventBridge Scheduler starts it, Dagster runs the source checks
and `dbt build` (in Athena), the container exits. There is no always-on Dagster server.

Run history survives in S3. Dagster keeps it in SQLite files under DAGSTER_HOME; the task
downloads them from s3://<DAGSTER_HOME_BUCKET>/<DAGSTER_HOME_PREFIX> before the run and uploads
what changed after it. The per-run event logs (history/runs/<run id>.db) and compute logs
(storage/) are only uploaded: the run itself needs the indexes, not old runs' details.
To browse the AWS runs in the local Dagster UI: scripts/dagster_aws_ui.sh.

Exit code 1 when the run failed (a model error or a dbt test with severity error). Every run
writes the CloudWatch metrics Warnings, Failures and DurationSeconds (namespace BahnPulse), which
the alarms bahn-pulse-dbt-failed and bahn-pulse-dbt-not-run watch. Failed source checks
(stale bronze, API errors) count as failures too, without failing the run.

Usage (in the container):
    python -m bahn_pulse.orchestration.nightly [job name, default nightly]
"""

from __future__ import annotations

import logging
import os
import re
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

log = logging.getLogger(__name__)

NAMESPACE = "BahnPulse"
# what the run does not need from earlier runs (still uploaded, for the UI)
_RUN_DETAIL = re.compile(r"^(history/runs/[0-9a-f-]{36}\.db|storage/.*)$")
_LOCAL_ONLY = {"dagster.yaml"}  # instance config comes with the image


@dataclass(frozen=True)
class RunSummary:
    success: bool
    warnings: int
    failures: int
    failed_checks: list[str]


def _needed_for_run(relative: str) -> bool:
    return relative not in _LOCAL_ONLY and not _RUN_DETAIL.match(relative)


Snapshot = dict[str, tuple[int, int]]  # relative path -> (size, mtime)


def _snapshot(home: Path) -> Snapshot:
    return {
        str(p.relative_to(home)): (p.stat().st_size, p.stat().st_mtime_ns)
        for p in home.rglob("*")
        if p.is_file()
    }


def download_home(s3: Any, bucket: str, prefix: str, home: Path) -> int:
    count = 0
    for page in s3.get_paginator("list_objects_v2").paginate(Bucket=bucket, Prefix=prefix):
        for obj in page.get("Contents", []):
            relative = obj["Key"][len(prefix) :]
            if not relative or not _needed_for_run(relative):
                continue
            target = home / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            s3.download_file(bucket, obj["Key"], str(target))
            count += 1
    return count


def changed_files(before: Snapshot, after: Snapshot) -> list[str]:
    return sorted(k for k, v in after.items() if k not in _LOCAL_ONLY and before.get(k) != v)


def upload_home(s3: Any, bucket: str, prefix: str, home: Path, files: list[str]) -> None:
    for relative in files:
        s3.upload_file(str(home / relative), bucket, prefix + relative)


def summarize(result: Any) -> RunSummary:
    """Warnings and failures from the asset check results of an ExecuteInProcessResult."""
    from dagster import AssetCheckSeverity

    failed = [e for e in result.get_asset_check_evaluations() if not e.passed]
    errors = [e for e in failed if e.severity == AssetCheckSeverity.ERROR]
    failures = len(errors)
    if not result.success and failures == 0:
        failures = 1  # a model error fails the run without a failed check
    return RunSummary(
        success=result.success,
        warnings=len(failed) - len(errors),
        failures=failures,
        failed_checks=sorted(
            f"{e.asset_check_key.asset_key.to_user_string()}:{e.asset_check_key.name}"
            f" ({e.severity.value})"
            for e in failed
        ),
    )


def put_metrics(cloudwatch: Any, summary: RunSummary, seconds: float) -> None:
    """Same metrics as the dbt Lambda (no dimensions), so dashboard and alarms see both.
    PutMetricData, not EMF: ECS's awslogs driver does not turn EMF lines into metrics."""
    cloudwatch.put_metric_data(
        Namespace=NAMESPACE,
        MetricData=[
            {"MetricName": "Warnings", "Value": summary.warnings, "Unit": "Count"},
            {"MetricName": "Failures", "Value": summary.failures, "Unit": "Count"},
            {"MetricName": "DurationSeconds", "Value": round(seconds, 1), "Unit": "Seconds"},
        ],
    )


def run_job(job_name: str) -> RunSummary:
    from dagster import DagsterInstance

    from bahn_pulse.orchestration.definitions import defs

    job = defs.resolve_job_def(job_name)
    with DagsterInstance.get() as instance:
        result = job.execute_in_process(instance=instance, raise_on_error=False)
    return summarize(result)


def main(argv: list[str] | None = None) -> int:
    import boto3

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    job_name = (argv if argv is not None else sys.argv[1:] or ["nightly"])[0]
    home = Path(os.environ["DAGSTER_HOME"])
    bucket = os.environ["DAGSTER_HOME_BUCKET"]
    prefix = os.environ.get("DAGSTER_HOME_PREFIX", "dagster_home/")
    s3 = boto3.client("s3")

    log.info("downloaded %d files of run history", download_home(s3, bucket, prefix, home))
    before = _snapshot(home)
    started = time.monotonic()
    summary = RunSummary(success=False, warnings=0, failures=1, failed_checks=[])
    try:
        summary = run_job(job_name)
    finally:
        # metrics and history also when the run crashed, so the alarm and the UI show it
        seconds = time.monotonic() - started
        log.info("dagster result job=%s seconds=%.0f %s", job_name, seconds, summary)
        put_metrics(boto3.client("cloudwatch"), summary, seconds)
        files = changed_files(before, _snapshot(home))
        upload_home(s3, bucket, prefix, home, files)
        log.info("uploaded %d files of run history", len(files))
    return 0 if summary.success else 1


if __name__ == "__main__":
    sys.exit(main())
