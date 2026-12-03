#!/usr/bin/env bash
# Print the tag of the Dagster image: a hash of every file the image is built from
# (git blob ids of the committed files), so the same content always gets the same tag.
# Run from the repository root. The deploy workflow skips the build when ECR has the tag.
set -euo pipefail

git ls-files -s Dockerfile .dockerignore pyproject.toml uv.lock README.md src config dbt \
  | sha256sum | cut -c1-16
