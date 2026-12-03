import csv
import datetime as dt

from bahn_pulse.export.gold import s3_location, write_export_info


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
