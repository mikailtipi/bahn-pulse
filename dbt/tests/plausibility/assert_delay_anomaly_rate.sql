{#
  Delays outside [-30, 720] minutes. They exist in DB's own data (2026-12: ~30 events a day, e.g.
  actual time exactly 2 h or 24 h before the plan, even with timeType REAL) and are kept as
  delivered. The test watches their rate: normal is ~100 in 3 days.
#}
{{ config(severity='warn', warn_if='>300', error_if='>3000') }}

SELECT hk_trip_stop, event_type, planned_utc, actual_utc, final_time_type, delay_min
FROM {{ ref('fct_stop_event') }}
WHERE final_event_utc > current_timestamp - INTERVAL '3' DAY
    AND (delay_min < -30 OR delay_min > 720)
