-- Punctuality over the day: local planned hour x weekday/weekend x segment (arrivals).
SELECT
    hour(f.planned_local) AS hour_local,
    day_of_week(f.planned_local) >= 6 AS is_weekend,
    coalesce(t.segment, 'unknown') AS segment,
    count_if(NOT f.is_cancelled) AS arrivals,
    count_if(NOT f.is_cancelled AND f.is_on_time) AS on_time_arrivals,
    sum(CASE WHEN NOT f.is_cancelled THEN f.delay_min END) AS delay_min_sum,
    count_if(f.is_cancelled) AS cancelled_arrivals
FROM {{ ref('fct_stop_event') }} AS f
LEFT JOIN {{ ref('dim_train') }} AS t ON t.hk_train = f.hk_train
WHERE f.event_type = 'arr'
GROUP BY 1, 2, 3
