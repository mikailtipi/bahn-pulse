-- The factless fact holds exactly the cancelled stop events of fct_stop_event (last 3 days).
SELECT coalesce(e.hk_trip_stop, c.hk_trip_stop) AS hk_trip_stop,
    e.hk_trip_stop IS NULL AS only_in_cancelled_fact
FROM (
    SELECT hk_trip_stop FROM {{ ref('fct_stop_event') }}
    WHERE is_cancelled AND final_event_utc > current_timestamp - INTERVAL '3' DAY
        AND final_event_utc < current_timestamp - INTERVAL '1' DAY
) AS e
FULL OUTER JOIN (
    SELECT hk_trip_stop FROM {{ ref('fct_cancelled_stop') }}
    WHERE final_event_utc > current_timestamp - INTERVAL '3' DAY
        AND final_event_utc < current_timestamp - INTERVAL '1' DAY
) AS c ON c.hk_trip_stop = e.hk_trip_stop
WHERE e.hk_trip_stop IS NULL OR c.hk_trip_stop IS NULL
