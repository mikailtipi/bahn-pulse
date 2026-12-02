-- The second time axis comes before the third: we cannot load a forecast before we polled it.
SELECT hk_trip_stop, knowledge_ts, load_dts
FROM {{ ref('sat_trip_stop_change') }}
WHERE knowledge_ts > current_timestamp - INTERVAL '2' DAY
    AND knowledge_ts > load_dts
