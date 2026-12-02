{#
  The star of the project. Bitemporal fact: one row per stop event and forecast version.
  - event time: final_event_utc / planned time (date_key, time_key) of the stop event;
  - knowledge time: knowledge_valid_from = the poll that first showed this forecast,
    knowledge_valid_to = the poll that showed the next one (9999-12-31 for the latest).
    OpenBoards has no publish time, so knowledge time is our poll time and its precision is the
    station's poll interval (tier 1: 2 min, tier 2: 10 min, tier 3: 60 min).
  "What did DB forecast for this stop at time T?" =
      WHERE knowledge_valid_from <= T AND T < knowledge_valid_to
  forecast_error_min = forecast_delay_min - final_delay_min (negative = DB was too optimistic);
  lead_time_min = minutes from knowing the forecast to the event (negative: learnt afterwards).
  Dimension keys come from fct_stop_event (same stop event, same run window).
#}
{%- set src = ref('bsat_forecast_error') %}
{{ config(
    materialized='incremental',
    incremental_strategy='append',
    table_type='iceberg',
    partitioned_by=['day(final_event_utc)'],
    pre_hook="{{ fact_delete_window('final_event_utc') }}"
) }}
{%- set w = fact_window('final_event_utc', src) %}
{%- set bounds = " > TIMESTAMP '" ~ w['start'] ~ "' AND {a}.final_event_utc <= TIMESTAMP '" ~ w['end'] ~ "'" %}

SELECT
    f.hk_trip_stop,
    f.version_no,
    f.knowledge_ts AS knowledge_valid_from,
    coalesce(f.knowledge_valid_to, TIMESTAMP '9999-12-31 00:00:00') AS knowledge_valid_to,
    f.knowledge_valid_to IS NULL AS is_latest_version,
    s.event_type,
    s.station_sk,
    s.hk_train,
    s.hk_line,
    s.hk_operator,
    s.date_key,
    s.time_key,
    s.stop_status_key,
    s.weather_band_key,
    s.disruption_event_key,
    s.tier,
    f.time_type,
    f.cancelled AS is_cancelled_forecast,
    f.delay_min AS forecast_delay_min,
    f.final_delay_min,
    f.forecast_error_min,
    abs(f.forecast_error_min) AS abs_forecast_error_min,
    f.lead_time_min,
    {{ lead_time_bucket('f.lead_time_min') }} AS lead_time_bucket,
    f.final_time_type,
    f.final_cancelled AS is_cancelled_final,
    f.final_event_utc,
    CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp) AS loaded_at
FROM {{ src }} AS f
INNER JOIN {{ ref('fct_stop_event') }} AS s
    ON s.hk_trip_stop = f.hk_trip_stop
WHERE f.final_event_utc{{ bounds | replace('{a}', 'f') }}
    AND s.final_event_utc{{ bounds | replace('{a}', 's') }}
