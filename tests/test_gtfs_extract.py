import gzip
import io
import json
import zipfile

from bahn_pulse.ingestion import gtfs_extract


def make_zip() -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as z:
        # gtfs.de order: stop_name first; BOM like real files
        z.writestr("stops.txt", "﻿stop_name,stop_id,stop_lat\nAachen Hbf,68ld,50.7678\n")
        z.writestr("trips.txt", "route_id,service_id,trip_id\nr1,s1,t1\nr1,s1,t2\n")
        z.writestr("shapes.txt", "shape_id\nx\n")  # not a table we keep
    return buf.getvalue()


def test_extract_zip_writes_json_lines_by_column_name():
    files = gtfs_extract.extract_zip(make_zip(), "rv_free", "2026-11-28", "20261128T023813Z")
    stops_key = (
        "gtfs_files/stops/feed=rv_free/dt=2026-11-28/stops_rv_free_20261128T023813Z.jsonl.gz"
    )
    assert set(files) == {stops_key, stops_key.replace("stops", "trips")}
    data, rows = files[stops_key]
    assert rows == 1
    assert json.loads(gzip.decompress(data)) == {
        "stop_name": "Aachen Hbf",
        "stop_id": "68ld",
        "stop_lat": "50.7678",
    }
    assert files[stops_key.replace("stops", "trips")][1] == 2


def test_zip_key_pattern():
    m = gtfs_extract.ZIP_KEY_RE.match(
        "gtfs/fv_free/dt=2026-11-21/hour=09/gtfs_fv_free_20261121T094212Z.zip"
    )
    assert (m["feed"], m["dt"], m["version"]) == ("fv_free", "2026-11-21", "20261121T094212Z")
    assert gtfs_extract.ZIP_KEY_RE.match("gtfs/fv_free/dt=2026-11-21/hour=09/other.zip") is None


class FakeS3:
    def __init__(self, objects):
        self.objects = dict(objects)
        self.puts = []

    def get_paginator(self, name):
        s3 = self

        class P:
            def paginate(self, Bucket, Prefix):
                yield {"Contents": [{"Key": k} for k in s3.objects if k.startswith(Prefix)]}

        return P()

    def head_object(self, Bucket, Key):
        from botocore.exceptions import ClientError

        if Key not in self.objects:
            raise ClientError({"Error": {"Code": "404"}}, "HeadObject")

    def get_object(self, Bucket, Key):
        return {"Body": io.BytesIO(self.objects[Key])}

    def put_object(self, Bucket, Key, Body, **kwargs):
        self.objects[Key] = Body
        self.puts.append(Key)


def test_extract_missing_is_idempotent_and_writes_stops_last():
    zip_key = "gtfs/rv_free/dt=2026-11-28/hour=02/gtfs_rv_free_20261128T023813Z.zip"
    s3 = FakeS3({zip_key: make_zip()})
    assert gtfs_extract.extract_missing(s3, "b") == [zip_key]
    assert "/stops/" in s3.puts[-1]
    assert gtfs_extract.extract_missing(s3, "b") == []
