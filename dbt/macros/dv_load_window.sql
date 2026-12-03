{#
  Load control for the Raw Vault.

  Every incremental vault model reads a time window of a staging table. The window ends where
  that staging table ends and starts where the model's last successful load ended (minus
  var('dv_overlap_hours'), so late rows are picked up). Windows are logged in the Iceberg table
  bahn_pulse_raw_vault.dv_load_audit by a post-hook, which runs only after the model succeeded,
  so a failed run is simply repeated by the next one.

  Why a log table and not max(load_dts) of the target: a hub that gets no new keys for a day
  (hub_message on a quiet day) would otherwise keep re-reading an ever longer window.

  All vault loads are insert-only and idempotent, so an overlapping window never duplicates rows.
  At most var('bronze_max_hours') hours per run: a backfill is several runs.
#}

{% macro dv_audit_relation() -%}
"awsdatacatalog"."bahn_pulse_raw_vault"."dv_load_audit"
{%- endmacro %}


{% macro dv_create_audit_table() -%}
CREATE TABLE IF NOT EXISTS bahn_pulse_raw_vault.dv_load_audit (
    model string,
    window_start timestamp,
    window_end timestamp,
    loaded_at timestamp
)
LOCATION 's3://{{ env_var("LAKEHOUSE_BUCKET", "bahn-pulse-lakehouse-25dba53b") }}/bahn_pulse_raw_vault/dv_load_audit/'
TBLPROPERTIES ('table_type' = 'ICEBERG')
{%- endmacro %}


{% macro _scalar(sql) %}
  {% set rows = run_query(sql).rows %}
  {{ return(rows[0][0] if rows | length > 0 else none) }}
{% endmacro %}


{# The window for model `this` over `source` (a relation with a timestamp column `ts_col`).
   initial_lookback_hours: a first load starts this much before var('openboards_start'), for
   sources whose rows begin earlier (Business Vault events ending before the first poll). #}
{% macro dv_load_window(source, ts_col='polled_at_utc', initial_lookback_hours=0) %}
  {% set dtm = modules.datetime %}
  {% if not execute %}
    {{ return({'start': '1970-01-01 00:00:00', 'end': '1970-01-01 00:00:00', 'empty': true}) }}
  {% endif %}

  {% set last_end = none %}
  {% if is_incremental() %}
    {% set last_end = _scalar(
        "SELECT max(window_end) FROM " ~ dv_audit_relation() ~ " WHERE model = '" ~ this.identifier ~ "'"
    ) %}
  {% endif %}

  {% if last_end %}
    {% set start = last_end - dtm.timedelta(hours=var('dv_overlap_hours')) %}
  {% else %}
    {% set start = dtm.datetime.strptime(var('openboards_start'), '%Y-%m-%d-%H')
        - dtm.timedelta(hours=initial_lookback_hours, seconds=1) %}
  {% endif %}

  {# skip a gap without rows (e.g. a source that starts later than OpenBoards, like FaSta):
     otherwise each run would only step bronze_max_hours through empty time #}
  {% set first_ts = _scalar(
      "SELECT min(" ~ ts_col ~ ") FROM " ~ source
      ~ " WHERE " ~ ts_col ~ " > TIMESTAMP '" ~ start.strftime('%Y-%m-%d %H:%M:%S') ~ "'"
  ) %}
  {% if first_ts is not none and first_ts - dtm.timedelta(seconds=1) > start %}
    {% set start = first_ts - dtm.timedelta(seconds=1) %}
  {% endif %}

  {% set source_end = _scalar(
      "SELECT max(" ~ ts_col ~ ") FROM " ~ source
      ~ " WHERE " ~ ts_col ~ " > TIMESTAMP '" ~ start.strftime('%Y-%m-%d %H:%M:%S') ~ "'"
  ) %}
  {% set capped = start + dtm.timedelta(hours=var('bronze_max_hours')) %}
  {% if source_end is none %}
    {% set end = start %}
  {% else %}
    {% set end = [source_end, capped] | min %}
  {% endif %}

  {% set window = {
      'start': start.strftime('%Y-%m-%d %H:%M:%S.%f')[:23],
      'end': end.strftime('%Y-%m-%d %H:%M:%S.%f')[:23],
      'empty': end <= start,
  } %}
  {{ return(window) }}
{% endmacro %}


{# WHERE condition for a window on a staging timestamp column (partition column: pruned). #}
{% macro dv_window_filter(window, ts_col='polled_at_utc') -%}
  {%- if window['empty'] -%}
    false
  {%- else -%}
    {{ ts_col }} > TIMESTAMP '{{ window["start"] }}' AND {{ ts_col }} <= TIMESTAMP '{{ window["end"] }}'
  {%- endif -%}
{%- endmacro %}


{# Post-hook: log the window this model just loaded. Recomputes the same window (nothing it
   depends on changed in between). #}
{% macro dv_log_window(source, ts_col='polled_at_utc', initial_lookback_hours=0) %}
  {% set window = dv_load_window(source, ts_col, initial_lookback_hours) %}
  {# a full refresh starts the log over: older windows would make the next run skip ahead #}
  {% if execute and not is_incremental() %}
    {% do run_query("DELETE FROM " ~ dv_audit_relation() ~ " WHERE model = '" ~ this.identifier ~ "'") %}
  {% endif %}
  {% if window['empty'] %}
    SELECT 1
  {% else %}
    INSERT INTO {{ dv_audit_relation() }}
    VALUES (
        '{{ this.identifier }}',
        TIMESTAMP '{{ window["start"] }}',
        TIMESTAMP '{{ window["end"] }}',
        CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp)
    )
  {% endif %}
{% endmacro %}
