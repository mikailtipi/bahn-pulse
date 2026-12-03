import gzip
import io
import json
import zipfile

import pytest

from bahn_pulse.ingestion import dwd_extract

CAP = b"""<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<alert xmlns="urn:oasis:names:tc:emergency:cap:1.2">
  <identifier>2.49.0.0.276.0.DWD.PVW.2.DEU</identifier>
  <sent>2026-12-02T22:01:00+01:00</sent>
  <status>Actual</status>
  <msgType>Update</msgType>
  <references>opendata@dwd.de,2.49.0.0.276.0.DWD.PVW.1.DEU,2026-12-02T12:29:00+01:00</references>
  <info>
    <event>FROST</event>
    <severity>Minor</severity>
    <eventCode><valueName>II</valueName><value>22</value></eventCode>
    <eventCode><valueName>GROUP</valueName><value>FROST</value></eventCode>
    <onset>2026-12-02T17:00:00+01:00</onset>
    <expires>2026-12-03T10:00:00+01:00</expires>
    <headline>Amtliche WARNUNG vor FROST</headline>
    <area>
      <areaDesc>polygonal event area</areaDesc>
      <polygon>50.0,9.0 50.0,10.0 51.0,10.0 50.0,9.0</polygon>
      <altitude>0.0</altitude>
      <ceiling>9842.5197</ceiling>
    </area>
    <area>
      <areaDesc>Gemeinde X</areaDesc>
      <geocode><valueName>WARNCELLID</valueName><value>809574465</value></geocode>
    </area>
  </info>
</alert>"""


def test_polygon_wkt_swaps_to_lon_lat_and_closes():
    assert dwd_extract.polygon_wkt("50.0,9.0 50.0,10.0 51.0,10.0") == (
        "POLYGON((9.0 50.0, 10.0 50.0, 10.0 51.0, 9.0 50.0))"
    )


def test_alert_rows_reads_the_fields_we_use():
    [row] = dwd_extract.alert_rows(CAP, package="p", dataset="warnings_diff")
    assert row["msg_type"] == "Update"
    assert row["references"] == ["2.49.0.0.276.0.DWD.PVW.1.DEU"]
    assert (row["event"], row["event_group"], row["event_code_ii"], row["severity"]) == (
        "FROST",
        "FROST",
        "22",
        "Minor",
    )
    assert row["warncell_ids"] == ["809574465"]
    assert row["polygons"] == ["POLYGON((9.0 50.0, 10.0 50.0, 10.0 51.0, 9.0 50.0))"]
    assert row["ceiling_m"] == 3000.0


def test_extract_zip_writes_one_line_per_alert():
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as z:
        z.writestr("a.xml", CAP)
    data, count = dwd_extract.extract_zip(buf.getvalue(), package="p", dataset="warnings_diff")
    lines = gzip.decompress(data).decode().splitlines()
    assert count == 1
    assert json.loads(lines[0])["identifier"] == "2.49.0.0.276.0.DWD.PVW.2.DEU"


def test_alerts_key():
    key = "dwd/warnings_diff/dt=2026-12-02/hour=12/Z_CAP_X_DE.zip"
    assert (
        dwd_extract.alerts_key(key) == "dwd_files/alerts/dt=2026-12-02/hour=12/Z_CAP_X_DE.jsonl.gz"
    )
    with pytest.raises(ValueError, match="not a DWD zip key"):
        dwd_extract.alerts_key("dwd/other/x.zip")
