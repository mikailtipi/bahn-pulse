"""Make DWD warnings queryable: unpack each stored CAP zip into one gzip JSON-lines file.

Bronze keeps DWD's zips unchanged (dwd/warnings_diff/..., dwd/warnings_status/...). Athena
cannot read zips or CAP XML, so every zip is rewritten next to them as one JSON line per alert:

    dwd_files/alerts/dt=<dt>/hour=<hour>/<DWD zip name without .zip>.jsonl.gz

A line holds what the warehouse needs: the alert identifier, message type (Alert / Update /
Cancel), the alerts it replaces (CAP ``references``), event, severity, onset / expires, the warn
cell ids (municipalities) and the event polygons as WKT (lon lat order) for point-in-polygon
matching with stations. The same alert appears in several packages (each DIFF that changed it
and every daily STATUS); dbt deduplicates by identifier.

Idempotent: a zip whose JSON-lines file exists is skipped, so the hourly DWD Lambda also fills
in anything stored but not yet extracted (and a first run backfills everything).

Usage:
    uv run python -m bahn_pulse.ingestion.dwd_extract
"""

from __future__ import annotations

import gzip
import io
import json
import logging
import re
import xml.etree.ElementTree as ET
import zipfile
from typing import Any

log = logging.getLogger(__name__)

NS = {"c": "urn:oasis:names:tc:emergency:cap:1.2"}
ZIP_KEY_RE = re.compile(
    r"^dwd/(?P<dataset>warnings_diff|warnings_status)/dt=(?P<dt>\d{4}-\d{2}-\d{2})/"
    r"hour=(?P<hour>\d{2})/(?P<name>[^/]+)\.zip$"
)


def alerts_key(zip_key: str) -> str:
    m = ZIP_KEY_RE.match(zip_key)
    if not m:
        raise ValueError(f"not a DWD zip key: {zip_key}")
    return f"dwd_files/alerts/dt={m['dt']}/hour={m['hour']}/{m['name']}.jsonl.gz"


def polygon_wkt(cap_polygon: str) -> str:
    """CAP polygon ("lat,lon lat,lon ...", closed) to WKT ("POLYGON((lon lat, ...))")."""
    points = []
    for pair in cap_polygon.split():
        lat, lon = pair.split(",")
        points.append(f"{float(lon)} {float(lat)}")
    if points[0] != points[-1]:
        points.append(points[0])
    return f"POLYGON(({', '.join(points)}))"


def _text(element: ET.Element, path: str) -> str | None:
    return element.findtext(path, namespaces=NS)


def alert_rows(xml: bytes, *, package: str, dataset: str) -> list[dict[str, Any]]:
    """One row per CAP <info> block (DWD sends one, in German)."""
    root = ET.fromstring(xml)  # noqa: S314 - trusted open-data source, no DTDs in CAP
    references = _text(root, "c:references")
    rows = []
    for info in root.findall("c:info", NS):
        event_codes = {
            _text(code, "c:valueName"): _text(code, "c:value")
            for code in info.findall("c:eventCode", NS)
        }
        areas = info.findall("c:area", NS)
        rows.append(
            {
                "package": package,
                "dataset": dataset,
                "identifier": _text(root, "c:identifier"),
                "sent": _text(root, "c:sent"),
                "status": _text(root, "c:status"),
                "msg_type": _text(root, "c:msgType"),
                # "sender,identifier,sent" triples separated by spaces
                "references": [r.split(",")[1] for r in references.split()] if references else [],
                "event": _text(info, "c:event"),
                "event_group": event_codes.get("GROUP"),
                "event_code_ii": event_codes.get("II"),
                "severity": _text(info, "c:severity"),
                "urgency": _text(info, "c:urgency"),
                "certainty": _text(info, "c:certainty"),
                "effective": _text(info, "c:effective"),
                "onset": _text(info, "c:onset"),
                "expires": _text(info, "c:expires"),
                "headline": _text(info, "c:headline"),
                "warncell_ids": sorted(
                    {
                        _text(g, "c:value")
                        for a in areas
                        for g in a.findall("c:geocode", NS)
                        if _text(g, "c:valueName") == "WARNCELLID"
                    }
                ),
                "polygons": [
                    polygon_wkt(p.text) for a in areas for p in a.findall("c:polygon", NS)
                ],
                "altitude_m": _feet_to_m(_text(areas[0], "c:altitude")) if areas else None,
                "ceiling_m": _feet_to_m(_text(areas[0], "c:ceiling")) if areas else None,
            }
        )
    return rows


def _feet_to_m(value: str | None) -> float | None:
    # CAP altitude/ceiling are in feet (DWD: 9842.5197 ft = 3000 m)
    return round(float(value) * 0.3048, 1) if value else None


def extract_zip(body: bytes, *, package: str, dataset: str) -> tuple[bytes, int]:
    out = io.BytesIO()
    count = 0
    with (
        zipfile.ZipFile(io.BytesIO(body)) as z,
        gzip.GzipFile(fileobj=out, mode="wb", mtime=0) as gz,
    ):
        for name in sorted(z.namelist()):
            for row in alert_rows(z.read(name), package=package, dataset=dataset):
                gz.write((json.dumps(row, ensure_ascii=False) + "\n").encode())
                count += 1
    return out.getvalue(), count


def _keys(s3: Any, bucket: str, prefix: str) -> set[str]:
    keys: set[str] = set()
    for page in s3.get_paginator("list_objects_v2").paginate(Bucket=bucket, Prefix=prefix):
        keys.update(obj["Key"] for obj in page.get("Contents", []))
    return keys


def extract_all(s3: Any, bucket: str) -> dict[str, int]:
    """Extract every DWD zip in bronze that has no JSON-lines file yet."""
    zips = {k for k in _keys(s3, bucket, "dwd/") if ZIP_KEY_RE.match(k)}
    done = _keys(s3, bucket, "dwd_files/alerts/")
    todo = sorted(k for k in zips if alerts_key(k) not in done)
    stats = {"extracted": 0, "alerts": 0, "skipped": len(zips) - len(todo)}
    for key in todo:
        m = ZIP_KEY_RE.match(key)
        body = s3.get_object(Bucket=bucket, Key=key)["Body"].read()
        data, count = extract_zip(body, package=m["name"], dataset=m["dataset"])
        s3.put_object(
            Bucket=bucket,
            Key=alerts_key(key),
            Body=data,
            ContentType="application/x-ndjson",
            ContentEncoding="gzip",
            Metadata={"source-key": key, "alerts": str(count)},
        )
        stats["extracted"] += 1
        stats["alerts"] += count
    log.info("dwd extract stats=%s", stats)
    return stats


def main() -> None:
    import boto3

    from bahn_pulse.settings import bronze_bucket, load_dotenv

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    load_dotenv()
    print(extract_all(boto3.client("s3"), bronze_bucket()))


if __name__ == "__main__":
    main()
