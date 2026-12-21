{#
  Load window of an incremental fact over final_event_utc (or another event timestamp).

  Facts are merged, not appended: each run re-processes the last var('fact_lookback_hours')
  (48 h) before the newest row of the fact, so late-arriving context (weather is loaded once a
  day for the previous day; DB messages can come late) updates rows that were already written.
  At most var('fact_max_days') days per run, so a first load or a backfill is several runs and a
  single query stays far below the workgroup's 10 GB cap.

  Returns {'start', 'end'} as timestamp literals' text: rows with start < ts <= end.
#}
{% macro fact_window(ts_col='final_event_utc', source=none) %}
  {% set dtm = modules.datetime %}
  {% if not execute %}
    {{ return({'start': '1970-01-01 00:00:00', 'end': '1970-01-01 00:00:00'}) }}
  {% endif %}
  {% set last = none %}
  {% if is_incremental() %}
    {% set last = _scalar("SELECT max(" ~ ts_col ~ ") FROM " ~ this) %}
  {% endif %}
  {% if last %}
    {% set start = last - dtm.timedelta(hours=var('fact_lookback_hours')) %}
  {% else %}
    {% set start = dtm.datetime(1970, 1, 1) %}
    {% if source is not none %}
      {% set first = _scalar("SELECT min(" ~ ts_col ~ ") FROM " ~ source) %}
      {% if first %}{% set start = first - dtm.timedelta(seconds=1) %}{% endif %}
    {% endif %}
  {% endif %}
  {% set end = start + dtm.timedelta(days=var('fact_max_days')) %}
  {{ return({'start': start.strftime('%Y-%m-%d %H:%M:%S'), 'end': end.strftime('%Y-%m-%d %H:%M:%S')}) }}
{% endmacro %}


{#
  UTC timestamp -> German local timestamp (Europe/Berlin, DST-aware), without time zone.
  Adds the zone's offset instead of casting: in Athena, CAST(<timestamp with time zone> AS timestamp)
  gives the UTC wall time, not the local one (tests/plausibility/assert_local_time_*).
#}
{% macro to_local(ts) -%}
date_add(
    'minute',
    timezone_hour(with_timezone({{ ts }}, 'UTC') AT TIME ZONE 'Europe/Berlin') * 60
    + timezone_minute(with_timezone({{ ts }}, 'UTC') AT TIME ZONE 'Europe/Berlin'),
    {{ ts }}
)
{%- endmacro %}

{% macro date_key(local_ts) -%}
CAST(date_format({{ local_ts }}, '%Y%m%d') AS integer)
{%- endmacro %}

{% macro time_key(local_ts) -%}
hour({{ local_ts }}) * 100 + minute({{ local_ts }})
{%- endmacro %}


{#
  Pre-hook of the facts: delete the rows this run re-processes, then the model appends them
  again (delete + insert, cheaper on Athena than a MERGE that scans the whole target).
  Computes the same window as the model (both read max() before the delete). If the run fails
  after the delete, the next run starts earlier and writes the rows again.
#}
{% macro fact_delete_window(ts_col='final_event_utc') %}
  {% if execute and is_incremental() %}
    {% set w = fact_window(ts_col) %}
    DELETE FROM {{ this }} WHERE {{ ts_col }} > TIMESTAMP '{{ w["start"] }}'
  {% else %}
    SELECT 1
  {% endif %}
{% endmacro %}
