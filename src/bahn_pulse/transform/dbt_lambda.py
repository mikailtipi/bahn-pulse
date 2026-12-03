"""Run dbt in AWS Lambda (function bahn-pulse-dbt, daily on EventBridge Scheduler).

The package (scripts/build_dbt_lambda.sh) holds dbt-core, dbt-athena and the dbt project with its
packages under dbt/. Event: {"args": [...]} replaces the default dbt arguments, for example
{"args": ["build", "--select", "staging"]}.

Two Lambda specifics:
- /var/task is read-only, so the project is copied to /tmp and dbt writes target/ and logs/ there.
- Lambda has no /dev/shm, so multiprocessing locks and queues fail. dbt runs its nodes in a
  thread pool and only uses them between threads, so thread locks and a thread queue do the
  same job (_patch_multiprocessing, applied in the handler only). The same goes for the
  ProcessPoolExecutor that the semantic manifest validator creates on every parse.
"""

from __future__ import annotations

import logging
import multiprocessing.pool
import multiprocessing.queues
import os
import shutil
import threading
import time
from collections import Counter
from pathlib import Path
from typing import Any

from bahn_pulse.metrics import put_metrics

log = logging.getLogger(__name__)

PACKAGED_PROJECT = Path(__file__).resolve().parents[2] / "dbt_project"
WORK_DIR = Path("/tmp/dbt")  # noqa: S108 - Lambda's only writable path
DEFAULT_ARGS = ["build", "--exclude", "resource_type:seed"]  # seeds change only with a deploy


class _ThreadLockContext:
    """Stands in for multiprocessing's spawn context: dbt asks it only for locks."""

    Lock = staticmethod(threading.Lock)
    RLock = staticmethod(threading.RLock)


def _pipe_queue_with_thread_locks() -> multiprocessing.queues.SimpleQueue:
    """multiprocessing's SimpleQueue is an OS pipe (works in Lambda) guarded by SemLocks (do
    not); the pool's worker handler waits on the pipe, so keep the pipe, swap the locks."""
    return multiprocessing.queues.SimpleQueue(ctx=_ThreadLockContext)


class _ThreadPoolContext:
    """The only thing ThreadPool takes from its context is SimpleQueue (its wake-up queue)."""

    SimpleQueue = staticmethod(_pipe_queue_with_thread_locks)


def _patch_multiprocessing() -> None:
    import concurrent.futures

    import dbt.mp_context
    import metricflow_semantic_interfaces.validations.semantic_manifest_validator as sm_validator

    dbt.mp_context._MP_CONTEXT = _ThreadLockContext()  # type: ignore[assignment]
    multiprocessing.pool.get_context = lambda: _ThreadPoolContext  # type: ignore[assignment]
    # the semantic manifest validator creates a ProcessPoolExecutor on every parse (only used
    # in multi-process mode, which dbt does not use); its SemLock needs /dev/shm
    sm_validator.ProcessPoolExecutor = concurrent.futures.ThreadPoolExecutor  # type: ignore[attr-defined]


def _prepare_project(source: Path = PACKAGED_PROJECT, work_dir: Path = WORK_DIR) -> Path:
    if not work_dir.exists():  # warm starts reuse the copy (and dbt's partial parse file)
        shutil.copytree(source, work_dir)
        # seed-paths is ../config (the repository's config/), so the seeds go next to the project
        shutil.copytree(source.parent / "config", work_dir.parent / "config", dirs_exist_ok=True)
    return work_dir


def dbt_args(event: dict[str, Any] | None, project_dir: Path) -> list[str]:
    args = list((event or {}).get("args") or DEFAULT_ARGS)
    return [
        *args,
        "--project-dir",
        str(project_dir),
        "--profiles-dir",
        str(project_dir),
        "--target",
        "lambda",
    ]


def summarize(result: Any) -> dict[str, Any]:
    """Counts per status plus the nodes that did not pass (from a dbtRunnerResult)."""
    nodes = list(getattr(result.result, "results", None) or [])
    statuses = Counter(str(r.status) for r in nodes)
    problems = [
        {"node": r.node.unique_id, "status": str(r.status), "message": (r.message or "")[:500]}
        for r in nodes
        if str(r.status) not in {"success", "pass"}
    ]
    return {
        "success": bool(result.success),
        "statuses": dict(statuses),
        "problems": problems,
        "exception": repr(result.exception) if result.exception else None,
    }


def run_metrics(summary: dict[str, Any], seconds: float) -> dict[str, tuple[float, str]]:
    """Test warnings, failed nodes (tests that failed, models that errored) and run time."""
    statuses = summary["statuses"]
    return {
        "Warnings": (statuses.get("warn", 0), "Count"),
        "Failures": (statuses.get("fail", 0) + statuses.get("error", 0), "Count"),
        "DurationSeconds": (round(seconds, 1), "Seconds"),
    }


def handler(event: dict[str, Any] | None, context: Any) -> dict[str, Any]:
    logging.getLogger().setLevel(logging.INFO)
    os.environ.setdefault("DBT_SEND_ANONYMOUS_USAGE_STATS", "false")
    _patch_multiprocessing()
    project_dir = _prepare_project()

    from dbt.cli.main import dbtRunner

    args = dbt_args(event, project_dir)
    log.info("dbt %s", " ".join(args))
    started = time.monotonic()
    summary = summarize(dbtRunner().invoke(args))
    log.info("dbt result %s", summary)
    put_metrics(run_metrics(summary, time.monotonic() - started))
    if not summary["success"]:
        # Fail the invocation so the run shows up as an error in CloudWatch metrics and alarms.
        raise RuntimeError(f"dbt failed: {summary}")
    return summary
