{#
  Planned local time in fct_stop_event is German time: 1 h (winter) or 2 h (summer) ahead of UTC,
  never equal to it; date_key and time_key come from the local time.
#}
SELECT
    hk_trip_stop,
    planned_utc,
    planned_local,
    date_key,
    time_key
FROM {{ ref('fct_stop_event') }}
WHERE final_event_utc > current_timestamp - INTERVAL '3' DAY
    AND planned_utc IS NOT NULL
    AND (
        date_diff('minute', planned_utc, planned_local) NOT IN (60, 120)
        OR date_key <> {{ date_key('planned_local') }}
        OR time_key <> {{ time_key('planned_local') }}
    )
