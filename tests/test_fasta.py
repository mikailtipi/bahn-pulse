import json
from datetime import UTC, datetime

import pytest

from bahn_pulse.ingestion import fasta

ITEM = {
    "equipmentnumber": 10906606,
    "type": "ELEVATOR",
    "description": "zu Gleis 6/7",
    "geocoordX": 9.7005148,
    "geocoordY": 50.0494346,
    "state": "ACTIVE",
    "stateExplanation": "available",
    "stationnumber": 2060,
    "operatorname": "DB InfraGO",
}


def test_parse_facilities_reads_the_contract(monkeypatch):
    monkeypatch.setattr(fasta, "MIN_FACILITIES", 1)
    [f] = fasta.parse_facilities([ITEM])
    assert (f.equipment_number, f.type, f.state, f.station_number) == (
        10906606,
        "ELEVATOR",
        "ACTIVE",
        2060,
    )
    assert (f.lon, f.lat) == (9.7005148, 50.0494346)


def test_parse_facilities_rejects_a_short_answer():
    with pytest.raises(ValueError, match="only 1"):
        fasta.parse_facilities([ITEM])


def test_parse_facilities_rejects_an_unknown_state(monkeypatch):
    monkeypatch.setattr(fasta, "MIN_FACILITIES", 1)
    with pytest.raises(ValueError, match="state"):
        fasta.parse_facilities([{**ITEM, "state": "BROKEN"}])


def test_bronze_record_is_one_json_line():
    polled_at = datetime(2026, 12, 3, 9, 0, tzinfo=UTC)
    data = fasta.bronze_record([ITEM], polled_at, 200)
    assert data.count(b"\n") == 1
    record = json.loads(data)
    assert record["polled_at"] == "2026-12-03T09:00:00+00:00"
    assert record["facility_count"] == 1
    assert record["response"] == [ITEM]
