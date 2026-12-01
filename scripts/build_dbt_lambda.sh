#!/usr/bin/env bash
# Build the dbt Lambda package (arm64, Python 3.12) into build/lambda-dbt/.
# Holds dbt-core + dbt-athena, the bahn_pulse package and the dbt project with its packages (as dbt_project/: dbt/ is the dbt-core package).
# Terraform zips that folder. Run from the repository root.
set -euo pipefail

OUT=build/lambda-dbt
rm -rf "$OUT"
mkdir -p "$OUT"

# dbt-core-experimental-parser is a 139 MB native binary that dbt only runs with
# --use-v2-parser; we never do, so it stays out (and so do its dependencies: --no-deps
# installs exactly the locked list).
uv export --no-default-groups --group dbt --no-hashes --no-emit-project --format requirements.txt \
  | grep -v '^dbt-core-experimental-parser' > build/requirements-dbt-lambda.txt
# manylinux_2_28: some wheels (rapidfuzz) are not built for 2014 any more; Lambda's
# Amazon Linux 2023 has glibc 2.34.
uv pip install \
  --quiet \
  --no-deps \
  --target "$OUT" \
  --python-version 3.12 \
  --python-platform aarch64-manylinux_2_28 \
  --only-binary :all: \
  -r build/requirements-dbt-lambda.txt

cp -R src/bahn_pulse "$OUT/"
(cd dbt && uv run dbt deps --quiet)
rsync -a --exclude target --exclude logs --exclude .user.yml dbt/ "$OUT/dbt_project/"
mkdir -p "$OUT/config" && cp config/*.csv config/seeds.yml "$OUT/config/"
find "$OUT" -type d -name "__pycache__" -prune -exec rm -rf {} +

echo "Built $OUT ($(du -sh "$OUT" | cut -f1))"
