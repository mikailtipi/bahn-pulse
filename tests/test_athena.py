import re

import pytest

from bahn_pulse.athena.apply_views import SQL_DIR, run_query, view_files


class FakeAthena:
    def __init__(self, states: list[str]) -> None:
        self.states = states
        self.started: list[dict] = []

    def start_query_execution(self, **kwargs) -> dict:
        self.started.append(kwargs)
        return {"QueryExecutionId": "q1"}

    def get_query_execution(self, QueryExecutionId: str) -> dict:
        state = self.states.pop(0)
        return {"QueryExecution": {"Status": {"State": state, "StateChangeReason": "bad sql"}}}


def test_run_query_waits_until_done_in_project_workgroup():
    athena = FakeAthena(["QUEUED", "RUNNING", "SUCCEEDED"])
    sleeps: list[float] = []
    run_query(athena, "SELECT 1", sleep=sleeps.append)
    assert athena.started[0]["WorkGroup"] == "bahn-pulse"
    assert athena.started[0]["QueryExecutionContext"] == {"Database": "bahn_pulse_bronze"}
    assert len(sleeps) == 2


def test_run_query_raises_with_reason():
    with pytest.raises(RuntimeError, match="FAILED: bad sql"):
        run_query(FakeAthena(["FAILED"]), "SELECT x", sleep=lambda _: None)


def test_every_view_file_creates_the_view_it_is_named_after():
    files = view_files()
    assert files, f"no SQL files in {SQL_DIR}"
    for path in files:
        sql = path.read_text(encoding="utf-8")
        match = re.search(r"CREATE OR REPLACE VIEW (\w+) AS", sql)
        assert match, path.name
        assert path.stem.split("_", 1)[1] == match.group(1), path.name
