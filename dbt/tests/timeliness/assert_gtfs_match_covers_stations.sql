-- At least 98 % of StaDa stations match a stop of the newest GTFS version (2026-11: 98.9 %).
-- Counted per StaDa station: a station counts when any of its EVA numbers matched.
{{ config(severity='warn') }}

WITH newest AS (
    SELECT max(feed_version_date) AS v FROM {{ ref('bv_station_gtfs_match') }}
),

stations AS (
    SELECT hk_station, station_number FROM {{ ref('dim_station') }} WHERE is_current AND has_stada
),

covered AS (
    SELECT count(DISTINCT s.station_number) AS n
    FROM {{ ref('bv_station_gtfs_match') }} AS m
    CROSS JOIN newest
    INNER JOIN stations AS s ON s.hk_station = m.hk_station
    WHERE m.feed_version_date = newest.v
),

station_count AS (
    SELECT count(DISTINCT station_number) AS n FROM stations
)

SELECT covered.n AS covered, station_count.n AS stations
FROM covered CROSS JOIN station_count
WHERE covered.n < 0.98 * station_count.n
