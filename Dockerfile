# Dagster + dbt image for the nightly run in AWS (ECS Fargate, arm64; infra/terraform/live/dagster.tf).
# Built and pushed to ECR by the deploy workflow; tagged with a hash of everything copied in
# (scripts/dagster_image_tag.sh), so an unchanged image is not rebuilt.
FROM python:3.12.12-slim-bookworm

COPY --from=ghcr.io/astral-sh/uv:0.13.9 /uv /usr/local/bin/uv

ENV PYTHONUNBUFFERED=1 \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PROJECT_ENVIRONMENT=/app/.venv \
    PATH=/app/.venv/bin:$PATH \
    DAGSTER_HOME=/dagster_home \
    DBT_TARGET=aws \
    DBT_SEND_ANONYMOUS_USAGE_STATS=false

WORKDIR /app

# Dependencies first (cached layer): dbt-core, dbt-athena, Dagster, dagster-dbt.
COPY pyproject.toml uv.lock README.md ./
RUN uv sync --locked --no-default-groups --group orchestration --no-install-project \
    # 139 MB native binary that dbt only uses with --use-v2-parser (never here)
    && uv pip uninstall --python /app/.venv/bin/python dbt-core-experimental-parser

COPY src ./src
COPY config ./config
COPY dbt ./dbt
RUN uv sync --locked --no-default-groups --group orchestration --inexact \
    && cd dbt \
    && dbt deps \
    # the manifest Dagster loads; bucket names only matter at run time
    && ATHENA_RESULTS_BUCKET=parse-only LAKEHOUSE_BUCKET=parse-only dbt parse --target aws

RUN useradd --create-home --uid 1000 dagster \
    && mkdir -p /dagster_home \
    && printf 'telemetry:\n  enabled: false\n' > /dagster_home/dagster.yaml \
    && chown -R dagster:dagster /dagster_home /app/dbt
USER dagster

CMD ["python", "-m", "bahn_pulse.orchestration.nightly"]
