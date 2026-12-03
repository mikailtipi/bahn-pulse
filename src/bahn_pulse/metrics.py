"""CloudWatch custom metrics via the Embedded Metric Format (EMF).

A Lambda function prints one JSON line; CloudWatch Logs turns it into metrics, with no API
call, no extra permission and no latency. Namespace BahnPulse; few metrics, few dimensions
(the first 10 custom metrics are in the free tier).
"""

from __future__ import annotations

import json
import time
from collections.abc import Mapping

NAMESPACE = "BahnPulse"


def emf_line(
    metrics: Mapping[str, tuple[float, str]],
    dimensions: Mapping[str, str] | None = None,
    namespace: str = NAMESPACE,
    timestamp_ms: int | None = None,
) -> str:
    """One EMF log line. metrics: name -> (value, unit), e.g. {"ErrorRate": (2.5, "Percent")}."""
    dims = dict(dimensions or {})
    record: dict = {
        "_aws": {
            "Timestamp": timestamp_ms if timestamp_ms is not None else int(time.time() * 1000),
            "CloudWatchMetrics": [
                {
                    "Namespace": namespace,
                    "Dimensions": [sorted(dims)],
                    "Metrics": [{"Name": n, "Unit": u} for n, (_, u) in metrics.items()],
                }
            ],
        },
        **dims,
        **{n: v for n, (v, _) in metrics.items()},
    }
    return json.dumps(record, separators=(",", ":"))


def put_metrics(
    metrics: Mapping[str, tuple[float, str]], dimensions: Mapping[str, str] | None = None
) -> None:
    print(emf_line(metrics, dimensions), flush=True)
