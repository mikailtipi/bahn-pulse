{#
  Our punctuality next to DB's official monthly number, per month and DB segment
  (Fernverkehr, Nahverkehr, and Personenverkehr = both).
  Comparable scope, as DB defines it: arrivals at every intermediate and terminal stop of trains
  operated by the DB group (dim_operator.is_db_group), not cancelled, < 6 min late.
  Our final time is DB's actual time where it reported one (share_actual_time), else the last
  forecast. days_covered < days of the month = partial month (data collection started
  2026-11-24): do not compare those to DB's monthly figure.
#}
WITH arrivals AS (
    SELECT
        date_trunc('month', CAST(f.planned_local AS date)) AS month_start,
        CAST(f.planned_local AS date) AS planned_date,
        t.db_segment,
        f.is_on_time,
        f.final_time_type
    FROM {{ ref('fct_stop_event') }} AS f
    INNER JOIN {{ ref('dim_train') }} AS t ON t.hk_train = f.hk_train
    INNER JOIN {{ ref('dim_operator') }} AS o ON o.hk_operator = f.hk_operator
    WHERE f.event_type = 'arr'
        AND NOT f.is_cancelled
        AND o.is_db_group
        AND t.db_segment IS NOT NULL
),

ours AS (
    SELECT
        month_start,
        db_segment,
        count(*) AS arrivals,
        count_if(is_on_time) AS on_time_arrivals,
        count_if(final_time_type = 'REAL') AS actual_time_arrivals,
        count(DISTINCT planned_date) AS days_covered
    FROM arrivals
    GROUP BY GROUPING SETS ((month_start, db_segment), (month_start))
),

official AS (
    SELECT
        CAST(date_parse(month || '-01', '%Y-%m-%d') AS date) AS month_start,
        segment,
        punctuality_pct
    FROM {{ ref('ref_db_official_punctuality') }}
    WHERE measure = 'operational'
)

SELECT
    o.month_start,
    coalesce(o.db_segment, 'Personenverkehr') AS segment,
    o.arrivals,
    o.on_time_arrivals,
    round(100.0 * o.on_time_arrivals / o.arrivals, 2) AS punctuality_pct,
    round(1.0 * o.actual_time_arrivals / o.arrivals, 3) AS share_actual_time,
    o.days_covered,
    o.days_covered = day(last_day_of_month(o.month_start)) AS is_complete_month,
    x.punctuality_pct AS official_punctuality_pct,
    round(100.0 * o.on_time_arrivals / o.arrivals - x.punctuality_pct, 2) AS gap_pp
FROM ours AS o
LEFT JOIN official AS x
    ON x.month_start = o.month_start AND x.segment = coalesce(o.db_segment, 'Personenverkehr')
