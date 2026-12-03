import csv
import datetime as dt

from bahn_pulse.export.gold import s3_location, segments_geojson, write_export_info


def test_s3_location_splits_bucket_and_key():
    assert s3_location("s3://results-bucket/results/abc.csv") == (
        "results-bucket",
        "results/abc.csv",
    )


def test_write_export_info(tmp_path):
    now = dt.datetime(2026, 12, 3, 7, 0, tzinfo=dt.UTC)
    write_export_info(tmp_path, {"gold_a": 3, "gold_b": 0}, now)
    with (tmp_path / "export_info.csv").open() as f:
        rows = list(csv.DictReader(f))
    assert rows == [
        {"exported_at_utc": "2026-12-03 07:00:00", "table_name": "gold_a", "row_count": "3"},
        {"exported_at_utc": "2026-12-03 07:00:00", "table_name": "gold_b", "row_count": "0"},
    ]


def test_segments_geojson_keeps_busy_segments_as_lines():
    rows = [
        {
            "segment_id": "1-2",
            "lat_a": "50.1",
            "lon_a": "8.6",
            "lat_b": "50.2",
            "lon_b": "8.7",
            "trains": "40",
        },
        {
            "segment_id": "2-3",
            "lat_a": "50.2",
            "lon_a": "8.7",
            "lat_b": "50.3",
            "lon_b": "8.8",
            "trains": "5",
        },
    ]
    geojson = segments_geojson(rows, min_trains=30)
    assert [f["properties"]["segment_id"] for f in geojson["features"]] == ["1-2"]
    assert geojson["features"][0]["geometry"] == {
        "type": "LineString",
        "coordinates": [[8.6, 50.1], [8.7, 50.2]],
    }
