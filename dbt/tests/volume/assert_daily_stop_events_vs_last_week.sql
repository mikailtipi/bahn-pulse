{#
  Stop events per day compared with the same weekday a week before (weekends carry ~15-20 %
  less traffic, so a plain trailing average would cry wolf every Saturday). A day off by more
  than 25 % points to a poller outage or a change in the API. Days without a week-old
  partner pass. Newest day is skipped (still being written), and so is the oldest day of the
  window as a partner: it is cut by the window (or is the day collection started, 2026-11-24 16:20).
#}
{{ config(severity='warn') }}

WITH daily AS (
    SELECT date(final_event_utc) AS d, count(*) AS n
    FROM {{ ref('fct_stop_event') }}
    WHERE final_event_utc > current_timestamp - INTERVAL '12' DAY
    GROUP BY 1
)

SELECT cur.d, cur.n, prev.n AS n_week_before, round(1.0 * cur.n / prev.n - 1, 3) AS change
FROM daily AS cur
INNER JOIN daily AS prev ON prev.d = cur.d - INTERVAL '7' DAY
WHERE cur.d < (SELECT max(d) FROM daily)
    AND prev.d > (SELECT min(d) FROM daily)
    AND cur.d >= (SELECT max(d) FROM daily) - INTERVAL '4' DAY
    AND abs(1.0 * cur.n / prev.n - 1) > 0.25
