"""Dagster definitions: bronze sources, dbt models, checks and jobs.

Run the UI locally (it parses the dbt project on start):
    uv run dagster dev -m bahn_pulse.orchestration.definitions
"""

# No `from __future__ import annotations`: Dagster inspects the real type of `context`.
from pathlib import Path

from dagster import AssetExecutionContext, AssetSelection, Definitions, define_asset_job
from dagster_dbt import DbtCliResource, DbtProject, dbt_assets

from bahn_pulse.orchestration.bronze import bronze_assets, bronze_freshness_checks
from bahn_pulse.orchestration.quality import quality_checks
from bahn_pulse.settings import load_dotenv

load_dotenv()  # AWS profile and bucket names for local runs

REPO_ROOT = Path(__file__).resolve().parents[3]
DBT_DIR = REPO_ROOT / "dbt"

dbt_project = DbtProject(project_dir=DBT_DIR, profiles_dir=DBT_DIR)
dbt_project.prepare_if_dev()  # `dbt parse` when started by `dagster dev`


@dbt_assets(manifest=dbt_project.manifest_path)
def bahn_pulse_dbt_assets(context: AssetExecutionContext, dbt: DbtCliResource):
    """Every dbt seed and model as an asset; dbt tests become asset checks."""
    yield from dbt.cli(["build"], context=context).stream()


dbt_build_job = define_asset_job(
    "dbt_build", selection=AssetSelection.assets(bahn_pulse_dbt_assets), description="dbt build"
)

defs = Definitions(
    assets=[*bronze_assets, bahn_pulse_dbt_assets],
    asset_checks=[*bronze_freshness_checks, *quality_checks],
    jobs=[dbt_build_job],
    resources={"dbt": DbtCliResource(project_dir=dbt_project)},
)
