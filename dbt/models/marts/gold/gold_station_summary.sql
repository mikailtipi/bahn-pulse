{#
  One row per StaDa station (all its EVA numbers together) over the whole period: arrivals,
  punctuality, delay, cancellations, with position and tier for the map and station table.
#}
WITH events AS (
    SELECT
        s.station_number,
        f.is_cancelled,
        f.is_on_time,
        f.delay_min
    FROM {{ ref('fct_stop_event') }} AS f
    INNER JOIN {{ ref('dim_station') }} AS s ON s.station_sk = f.station_sk
    WHERE f.event_type = 'arr' AND s.station_number IS NOT NULL
),

stations AS (
    SELECT
        station_number,
        name,
        city,
        federal_state_code,
        product_line,
        tier,
        lat,
        lon,
        row_number() OVER (PARTITION BY station_number ORDER BY is_main DESC, eva_number) AS rn
    FROM {{ ref('dim_station') }}
    WHERE is_current AND has_stada
)

SELECT
    s.station_number,
    s.name AS station_name,
    s.city,
    s.federal_state_code,
    s.product_line,
    s.tier,
    s.lat,
    s.lon,
    count(*) AS planned_arrivals,
    count_if(NOT e.is_cancelled) AS arrivals,
    count_if(NOT e.is_cancelled AND e.is_on_time) AS on_time_arrivals,
    count_if(e.is_cancelled) AS cancelled_arrivals,
    sum(CASE WHEN NOT e.is_cancelled THEN e.delay_min END) AS delay_min_sum
FROM events AS e
INNER JOIN stations AS s ON s.station_number = e.station_number AND s.rn = 1
GROUP BY 1, 2, 3, 4, 5, 6, 7, 8
