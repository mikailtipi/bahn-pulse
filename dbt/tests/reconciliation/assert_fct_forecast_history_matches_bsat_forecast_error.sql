-- Every forecast version of the Business Vault is in the bitemporal fact, once: row counts per day agree.
-- Last 3 days, without the newest (still being written by the window load).
WITH bounds AS (
    SELECT date(max(final_event_utc)) AS newest_day FROM {{ ref('bsat_forecast_error') }}
    WHERE final_event_utc > current_timestamp - INTERVAL '5' DAY
),

bv AS (
    SELECT date(final_event_utc) AS d, count(*) AS n FROM {{ ref('bsat_forecast_error') }}
    WHERE final_event_utc > current_timestamp - INTERVAL '4' DAY GROUP BY 1
),

fct AS (
    SELECT date(final_event_utc) AS d, count(*) AS n FROM {{ ref('fct_delay_forecast_history') }}
    WHERE final_event_utc > current_timestamp - INTERVAL '4' DAY GROUP BY 1
)

SELECT bv.d, bv.n AS bv_rows, coalesce(fct.n, 0) AS fact_rows
FROM bv
CROSS JOIN bounds
LEFT JOIN fct ON fct.d = bv.d
WHERE bv.d < bounds.newest_day
    AND bv.d >= bounds.newest_day - INTERVAL '3' DAY
    AND bv.n <> coalesce(fct.n, 0)
