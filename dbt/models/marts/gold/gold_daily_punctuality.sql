{#
  Arrivals per local planned date, segment and operator group: punctuality (DB's < 6 min),
  delay and cancellations. Sums, so the dashboard can roll up to weeks or the whole period.
  is_complete_day: false for the first day (collection started 2026-11-24 16:20 UTC) and for the
  newest day (only a few settled events yet); charts use complete days only.
#}
WITH arrivals AS (
SELECT
    CAST(f.planned_local AS date) AS planned_date,
    coalesce(t.segment, 'unknown') AS segment,
    coalesce(t.db_segment, 'unknown') AS db_segment,
    coalesce(o.is_db_group, false) AS is_db_group,
    count(*) AS planned_arrivals,
    count_if(f.is_cancelled) AS cancelled_arrivals,
    count_if(NOT f.is_cancelled) AS arrivals,
    count_if(NOT f.is_cancelled AND f.is_on_time) AS on_time_arrivals,
    count_if(NOT f.is_cancelled AND f.delay_min >= 15) AS late_15_arrivals,
    sum(CASE WHEN NOT f.is_cancelled THEN f.delay_min END) AS delay_min_sum,
    count_if(NOT f.is_cancelled AND f.final_time_type = 'REAL') AS actual_time_arrivals
FROM {{ ref('fct_stop_event') }} AS f
LEFT JOIN {{ ref('dim_train') }} AS t ON t.hk_train = f.hk_train
LEFT JOIN {{ ref('dim_operator') }} AS o ON o.hk_operator = f.hk_operator
WHERE f.event_type = 'arr'
GROUP BY 1, 2, 3, 4
)

SELECT
    a.*,
    a.planned_date > min(a.planned_date) OVER ()
    AND a.planned_date < max(a.planned_date) OVER () AS is_complete_day
FROM arrivals AS a
