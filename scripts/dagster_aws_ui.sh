#!/usr/bin/env bash
# Open the Dagster UI locally with the run history of the nightly runs in AWS.
# The ECS task keeps Dagster's SQLite files in s3://<lakehouse bucket>/dagster_home/; this copies
# them to .dagster_home_aws/ and starts `dagster dev` on it (http://127.0.0.1:3001).
# Read-only in practice: nothing is copied back to S3. Run from the repository root.
set -euo pipefail

export AWS_PROFILE="${AWS_PROFILE:-bahn-pulse}"
BUCKET="${LAKEHOUSE_BUCKET:-$(terraform -chdir=infra/terraform/live output -raw lakehouse_bucket)}"
HOME_DIR="$PWD/.dagster_home_aws"

mkdir -p "$HOME_DIR"
aws s3 sync "s3://${BUCKET}/dagster_home/" "$HOME_DIR/" --exclude dagster.yaml --only-show-errors
printf 'telemetry:\n  enabled: false\n' > "$HOME_DIR/dagster.yaml"

DAGSTER_HOME="$HOME_DIR" exec uv run dagster dev -m bahn_pulse.orchestration.definitions \
  -h 127.0.0.1 -p 3001
