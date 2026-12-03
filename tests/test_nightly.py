from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

from dagster import AssetCheckKey, AssetCheckSeverity, AssetKey

from bahn_pulse.orchestration import nightly

RUN_ID = "0c3e4b7a-1f2d-4c5b-9a8e-123456789abc"


class FakeS3:
    def __init__(self, objects: dict[str, bytes]):
        self.objects = dict(objects)
        self.downloaded: list[str] = []

    def get_paginator(self, name: str):
        s3 = self

        class Paginator:
            def paginate(self, Bucket: str, Prefix: str):
                keys = sorted(k for k in s3.objects if k.startswith(Prefix))
                yield {"Contents": [{"Key": k} for k in keys]}

        return Paginator()

    def download_file(self, bucket: str, key: str, filename: str) -> None:
        self.downloaded.append(key)
        Path(filename).write_bytes(self.objects[key])

    def upload_file(self, filename: str, bucket: str, key: str) -> None:
        self.objects[key] = Path(filename).read_bytes()


def test_download_skips_old_run_details_and_config(tmp_path: Path) -> None:
    s3 = FakeS3(
        {
            "dagster_home/history/runs.db": b"runs",
            "dagster_home/history/runs/index.db": b"index",
            f"dagster_home/history/runs/{RUN_ID}.db": b"old run events",
            f"dagster_home/storage/{RUN_ID}/compute_logs/x.out": b"log",
            "dagster_home/dagster.yaml": b"telemetry: {}",
            "dagster_home/schedules/schedules.db": b"schedules",
        }
    )
    count = nightly.download_home(s3, "bucket", "dagster_home/", tmp_path)
    assert count == 3
    assert sorted(str(p.relative_to(tmp_path)) for p in tmp_path.rglob("*") if p.is_file()) == [
        "history/runs.db",
        "history/runs/index.db",
        "schedules/schedules.db",
    ]


def test_only_new_and_changed_files_are_uploaded(tmp_path: Path) -> None:
    (tmp_path / "history/runs").mkdir(parents=True)
    (tmp_path / "history/runs.db").write_bytes(b"runs")
    (tmp_path / "schedules.db").write_bytes(b"same")
    (tmp_path / "dagster.yaml").write_bytes(b"telemetry")
    before = nightly._snapshot(tmp_path)
    (tmp_path / "history/runs.db").write_bytes(b"runs + one more")
    (tmp_path / f"history/runs/{RUN_ID}.db").write_bytes(b"new run")
    files = nightly.changed_files(before, nightly._snapshot(tmp_path))
    assert files == ["history/runs.db", f"history/runs/{RUN_ID}.db"]

    s3 = FakeS3({})
    nightly.upload_home(s3, "bucket", "dagster_home/", tmp_path, files)
    assert sorted(s3.objects) == [
        "dagster_home/history/runs.db",
        f"dagster_home/history/runs/{RUN_ID}.db",
    ]


@dataclass
class Evaluation:
    asset_check_key: AssetCheckKey
    passed: bool
    severity: AssetCheckSeverity


@dataclass
class Result:
    success: bool
    evaluations: list[Evaluation]

    def get_asset_check_evaluations(self) -> list[Evaluation]:
        return self.evaluations


def _evaluation(name: str, passed: bool, severity: AssetCheckSeverity) -> Evaluation:
    return Evaluation(AssetCheckKey(AssetKey(["marts", "fct"]), name), passed, severity)


def test_summary_counts_failed_checks_by_severity() -> None:
    result = Result(
        success=True,
        evaluations=[
            _evaluation("ok", True, AssetCheckSeverity.ERROR),
            _evaluation("volume", False, AssetCheckSeverity.WARN),
            _evaluation("fresh", False, AssetCheckSeverity.ERROR),
        ],
    )
    summary = nightly.summarize(result)
    assert summary == nightly.RunSummary(
        success=True,
        warnings=1,
        failures=1,
        failed_checks=["marts/fct:fresh (ERROR)", "marts/fct:volume (WARN)"],
    )


def test_failed_run_without_failed_check_is_one_failure() -> None:
    summary = nightly.summarize(Result(success=False, evaluations=[]))
    assert (summary.success, summary.failures, summary.warnings) == (False, 1, 0)
