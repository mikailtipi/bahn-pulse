{#
  The headline analysis: how good is DB's delay forecast N minutes before the train actually
  arrives or departs? For every stop event that ended with DB's actual time (REAL) and was not
  cancelled, take the forecast that was valid at (actual time - N minutes) and compare it with
  the actual delay. One forecast per event and horizon, so events that DB updated often do not
  weigh more than quiet ones.
  An event counts for a horizon only if we already knew a forecast then (first poll before it):
  tier 3 stations (hourly polls) mostly drop out of the short horizons. No 120 min horizon: our
  poll window reaches 120 min past the planned time, so 120 min before the actual time only
  delayed trains are visible (selection bias).
  Grain: local event date x segment x tier x event type x horizon; sums, so any roll-up stays exact.
#}
WITH horizons AS (
    SELECT h AS horizon_min
    FROM UNNEST(ARRAY[2, 5, 10, 15, 30, 45, 60, 90]) AS t (h)
),

versions AS (
    SELECT
        f.hk_trip_stop,
        f.hk_train,
        f.tier,
        f.event_type,
        f.final_event_utc,
        f.knowledge_valid_from,
        f.knowledge_valid_to,
        f.forecast_delay_min,
        f.final_delay_min,
        f.forecast_error_min
    FROM {{ ref('fct_delay_forecast_history') }} AS f
    WHERE f.final_time_type = 'REAL'
        AND NOT f.is_cancelled_final
        AND NOT f.is_cancelled_forecast
        AND f.forecast_error_min IS NOT NULL
)

SELECT
    CAST({{ to_local('v.final_event_utc') }} AS date) AS event_date,
    coalesce(t.segment, 'unknown') AS segment,
    v.tier,
    v.event_type,
    h.horizon_min,
    count(*) AS forecasts,
    sum(abs(v.forecast_error_min)) AS abs_error_min_sum,
    sum(v.forecast_error_min) AS error_min_sum,
    count_if(abs(v.forecast_error_min) <= 1) AS within_1_min,
    count_if(abs(v.forecast_error_min) < 3) AS within_3_min,
    count_if(v.final_delay_min >= 6 AND v.forecast_delay_min < 6) AS missed_late,
    count_if(v.final_delay_min >= 6) AS late
FROM versions AS v
INNER JOIN horizons AS h
    ON v.knowledge_valid_from <= v.final_event_utc - h.horizon_min * INTERVAL '1' MINUTE
    AND v.final_event_utc - h.horizon_min * INTERVAL '1' MINUTE < v.knowledge_valid_to
LEFT JOIN {{ ref('dim_train') }} AS t ON t.hk_train = v.hk_train
GROUP BY 1, 2, 3, 4, 5
