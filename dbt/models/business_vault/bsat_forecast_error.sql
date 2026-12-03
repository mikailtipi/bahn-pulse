{#
  How good was each of DB's forecasts? One row per forecast version of a final stop event
  (sat_trip_stop_change), with the delay it predicted and the delay that happened.

  - knowledge_ts .. knowledge_valid_to: when this version was DB's current state (poll time;
    precision = the station tier's poll interval). valid_to is NULL for the last version.
  - delay_min: predicted (PREVIEW), actual (REAL) or planned (SCHEDULE) delay at that time.
  - forecast_error_min = delay_min - final_delay_min (positive: DB predicted more delay than
    happened). NULL when the event was cancelled.
  - lead_time_min: minutes from knowledge_ts to the final event time (negative: known after).
#}
{%- set src = ref('sat_trip_stop_change') %}
{{ config(
    materialized='incremental',
    incremental_strategy='append',
    partitioned_by=['day(final_event_utc)'],
    post_hook="{{ dv_log_window(ref('sat_trip_stop_change'), 'knowledge_ts') }}"
) }}
{%- set w = dv_load_window(src, 'knowledge_ts') %}

WITH v AS (
    {{ bv_stop_versions(w) }}
)

SELECT
    hk_trip_stop,
    knowledge_ts,
    knowledge_valid_to,
    version_no,
    event_type,
    time_type,
    cancelled,
    schedule_utc AS time_schedule_utc,
    time_utc,
    delay_min,
    final_event_utc,
    final_time_type,
    final_cancelled,
    final_delay_min,
    delay_min - final_delay_min AS forecast_error_min,
    date_diff('second', knowledge_ts, final_event_utc) / 60.0 AS lead_time_min,
    tier,
    CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp) AS load_dts,
    'bv:forecast_error' AS record_source
FROM v
{%- if is_incremental() %}
WHERE NOT EXISTS (
    SELECT 1 FROM {{ this }} AS t
    WHERE t.hk_trip_stop = v.hk_trip_stop
        AND t.final_event_utc > TIMESTAMP '{{ w["start"] }}' - INTERVAL '{{ var("bv_dedup_lookback_hours") }}' HOUR
)
{%- endif %}
