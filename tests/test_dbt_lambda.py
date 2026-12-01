import threading
from pathlib import Path
from types import SimpleNamespace

from bahn_pulse.transform import dbt_lambda


def test_dbt_args_default_and_override():
    project = Path("/work/dbt")
    default = dbt_lambda.dbt_args({}, project)
    assert default[:3] == ["build", "--exclude", "resource_type:seed"]
    assert default[-6:] == [
        "--project-dir",
        "/work/dbt",
        "--profiles-dir",
        "/work/dbt",
        "--target",
        "lambda",
    ]
    custom = dbt_lambda.dbt_args({"args": ["run", "-s", "staging"]}, project)
    assert custom[:3] == ["run", "-s", "staging"]


def test_prepare_project_copies_project_and_seeds(tmp_path):
    package = tmp_path / "task"
    (package / "dbt_project").mkdir(parents=True)
    (package / "dbt_project" / "dbt_project.yml").write_text("name: x\n")
    (package / "config").mkdir()
    (package / "config" / "station_tiers.csv").write_text("eva_number\n1\n")
    work = tmp_path / "tmp" / "dbt"

    assert dbt_lambda._prepare_project(package / "dbt_project", work) == work
    assert (work / "dbt_project.yml").exists()
    assert (tmp_path / "tmp" / "config" / "station_tiers.csv").exists()
    # a warm start keeps the existing copy
    assert dbt_lambda._prepare_project(package / "dbt_project", work) == work


def test_patched_multiprocessing_gives_thread_locks_and_pool(monkeypatch):
    import multiprocessing.pool
    import multiprocessing.synchronize

    import dbt.mp_context

    monkeypatch.setattr(dbt.mp_context, "_MP_CONTEXT", dbt.mp_context._MP_CONTEXT)
    monkeypatch.setattr(multiprocessing.pool, "get_context", multiprocessing.pool.get_context)

    def no_semlock(*args, **kwargs):  # what Lambda does: no /dev/shm
        raise OSError(38, "Function not implemented")

    monkeypatch.setattr(multiprocessing.synchronize.SemLock, "__init__", no_semlock)
    dbt_lambda._patch_multiprocessing()

    lock = dbt.mp_context.get_mp_context().RLock()
    with lock, lock:
        pass
    assert isinstance(dbt.mp_context.get_mp_context().Lock(), type(threading.Lock()))
    # the thread pool dbt runs its nodes in works with the thread queue
    with multiprocessing.pool.ThreadPool(2) as pool:
        assert pool.map(lambda x: x * 2, [1, 2, 3]) == [2, 4, 6]


def test_summarize_lists_problems():
    def node(uid, status, message=""):
        return SimpleNamespace(node=SimpleNamespace(unique_id=uid), status=status, message=message)

    result = SimpleNamespace(
        success=False,
        exception=None,
        result=SimpleNamespace(
            results=[
                node("model.a", "success"),
                node("test.b", "pass"),
                node("test.c", "fail", "3 rows"),
            ]
        ),
    )
    summary = dbt_lambda.summarize(result)
    assert summary["success"] is False
    assert summary["statuses"] == {"success": 1, "pass": 1, "fail": 1}
    assert summary["problems"] == [{"node": "test.c", "status": "fail", "message": "3 rows"}]
