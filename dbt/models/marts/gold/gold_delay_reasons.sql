-- Stop events with a DB cause code, by reason group (our classification), date and segment.
SELECT
    CAST(f.planned_local AS date) AS planned_date,
    coalesce(t.segment, 'unknown') AS segment,
    coalesce(r.reason_group, 'unmapped') AS reason_group,
    count(*) AS events,
    count_if(f.is_cancelled) AS cancelled_events,
    sum(CASE WHEN NOT f.is_cancelled THEN f.delay_min END) AS delay_min_sum,
    count_if(NOT f.is_cancelled) AS not_cancelled_events
FROM {{ ref('fct_stop_event') }} AS f
INNER JOIN {{ ref('dim_delay_reason') }} AS r ON r.hk_delay_reason = f.hk_delay_reason
LEFT JOIN {{ ref('dim_train') }} AS t ON t.hk_train = f.hk_train
WHERE r.code IS NOT NULL
GROUP BY 1, 2, 3
