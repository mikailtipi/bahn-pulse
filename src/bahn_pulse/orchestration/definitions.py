"""Dagster definitions: bronze sources, dbt models, checks and jobs.

In AWS, job `nightly` runs once a day in an ECS Fargate task (bahn_pulse.orchestration.nightly).
Run the UI locally (it parses the dbt project on start):
    uv run dagster dev -m bahn_pulse.orchestration.definitions
"""

# No `from __future__ import annotations`: Dagster inspects the real type of `context`.
import os
from pathlib import Path

from dagster import AssetExecutionContext, AssetSelection, Definitions, define_asset_job
from dagster_dbt import DbtCliResource, DbtProject, build_dbt_asset_selection, dbt_assets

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


# Seeds change only with a deploy (config/*.csv), which reloads them; daily runs skip them.
dbt_models = build_dbt_asset_selection([bahn_pulse_dbt_assets], dbt_exclude="resource_type:seed")
source_checks = AssetSelection.checks(*bronze_freshness_checks, *quality_checks)

dbt_build_job = define_asset_job(
    "dbt_build", selection=dbt_models, description="dbt build without seeds (models and tests)"
)
nightly_job = define_asset_job(
    "nightly",
    selection=dbt_models | source_checks,
    description=(
        "Daily in AWS (03:30 UTC): source checks on bronze (freshness, API health), then dbt build "
        "from staging to the gold tables, with every dbt test as an asset check."
    ),
)

defs = Definitions(
    assets=[*bronze_assets, bahn_pulse_dbt_assets],
    asset_checks=[*bronze_freshness_checks, *quality_checks],
    jobs=[dbt_build_job, nightly_job],
    # DBT_TARGET=aws in AWS (IAM role); locally the dev target (AWS profile)
    resources={"dbt": DbtCliResource(project_dir=dbt_project, target=os.environ.get("DBT_TARGET"))},
)
