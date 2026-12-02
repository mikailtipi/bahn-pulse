{#
  Factless fact: a planned stop that did not happen (the stop event's final state is
  cancelled). Counting rows answers "how many stops were cancelled, where, when, why"; the
  cancellation rate needs fct_stop_event as the denominator. Same keys as fct_stop_event.
#}
{{ config(
    materialized='incremental',
    incremental_strategy='append',
    table_type='iceberg',
    partitioned_by=['day(final_event_utc)'],
    pre_hook="{{ fact_delete_window('final_event_utc') }}"
) }}
{%- set w = fact_window('final_event_utc', ref('fct_stop_event')) %}

SELECT
    hk_trip_stop,
    hk_trip,
    event_type,
    station_sk,
    origin_station_sk,
    destination_station_sk,
    hk_train,
    hk_line,
    hk_operator,
    date_key,
    time_key,
    hk_delay_reason,
    weather_band_key,
    disruption_event_key,
    is_additional,
    tier,
    planned_utc,
    final_event_utc,
    CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp) AS loaded_at
FROM {{ ref('fct_stop_event') }}
WHERE is_cancelled
    AND final_event_utc > TIMESTAMP '{{ w["start"] }}' AND final_event_utc <= TIMESTAMP '{{ w["end"] }}'
