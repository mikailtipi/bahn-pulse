{#
  Final state of every stop event (arrival or departure of a trip at a station): actual time,
  delay against the plan, cancelled. One row per stop event, written once it is final
  (macros/bv_stop_versions.sql). Feeds fct_stop_event.

  final_time_type says how sure the delay is: REAL = actual time reported by DB;
  PREVIEW = no actual came, the last forecast stands in; SCHEDULE = no realtime data at all.
  is_on_time follows DB's definition: less than 6 minutes late.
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
    event_type,
    final_schedule_utc AS time_schedule_utc,
    final_time_utc AS time_utc,
    final_event_utc,
    final_time_type,
    final_delay_min AS delay_min,
    final_cancelled AS is_cancelled,
    final_delay_min < 6 AS is_on_time,
    final_platform AS platform,
    planned_platform AS platform_schedule,
    coalesce(final_platform <> planned_platform, false) AS is_platform_changed,
    additional AS is_additional,
    version_count,
    first_seen_ts,
    knowledge_ts AS last_change_ts,
    final_tier AS tier,
    CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp) AS load_dts,
    'bv:stop_delay' AS record_source
FROM v
WHERE version_no = version_count
{%- if is_incremental() %}
    AND NOT EXISTS (
        SELECT 1 FROM {{ this }} AS t
        WHERE t.hk_trip_stop = v.hk_trip_stop
            AND t.final_event_utc > TIMESTAMP '{{ w["start"] }}' - INTERVAL '{{ var("bv_dedup_lookback_hours") }}' HOUR
    )
{%- endif %}
