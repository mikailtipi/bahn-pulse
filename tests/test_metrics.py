import json

from bahn_pulse.metrics import emf_line
from bahn_pulse.transform.dbt_lambda import run_metrics


def test_emf_line_declares_metrics_and_dimensions():
    record = json.loads(
        emf_line({"ErrorRate": (2.5, "Percent")}, {"Tier": "1"}, timestamp_ms=1_700_000_000_000)
    )
    spec = record["_aws"]["CloudWatchMetrics"][0]
    assert spec["Namespace"] == "BahnPulse"
    assert spec["Dimensions"] == [["Tier"]]
    assert spec["Metrics"] == [{"Name": "ErrorRate", "Unit": "Percent"}]
    assert record["Tier"] == "1"
    assert record["ErrorRate"] == 2.5
    assert record["_aws"]["Timestamp"] == 1_700_000_000_000


def test_emf_line_without_dimensions():
    record = json.loads(emf_line({"Warnings": (2, "Count")}))
    assert record["_aws"]["CloudWatchMetrics"][0]["Dimensions"] == [[]]


def test_run_metrics_counts_failures_and_warnings():
    summary = {"statuses": {"success": 49, "pass": 228, "warn": 2, "fail": 1, "error": 1}}
    assert run_metrics(summary, 123.45) == {
        "Warnings": (2, "Count"),
        "Failures": (2, "Count"),
        "DurationSeconds": (123.5, "Seconds"),
    }
