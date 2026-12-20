{#
  Hourly weather per station (multi-active: one row per station and hour). Open-Meteo data is
  per 0.05 degree grid cell; each station gets its nearest cell. (Python's cell_of rounds half
  to even, SQL rounds half up, so the cell is found by distance, not recomputed.)
  Past weather does not change, so a (station, hour) already loaded is never loaded again.
  Only the last var('weather_lookback_days') days before the newest hour are read; a day
  backfilled later needs one run with a larger value.
#}
{{ config(partitioned_by=['month(hour_utc)']) }}

WITH stations AS (
    SELECT hk_station, lat, lon
    FROM {{ ref('stg_stada__stations') }}
    WHERE lat IS NOT NULL AND lon IS NOT NULL
),

cells AS (
    SELECT DISTINCT cell_id, cell_lat, cell_lon
    FROM {{ ref('stg_openmeteo__weather_hourly') }}
),

station_cell AS (
    SELECT hk_station, min_by(c.cell_id, power(c.cell_lat - s.lat, 2) + power(c.cell_lon - s.lon, 2)) AS cell_id
    FROM stations AS s
    INNER JOIN cells AS c
        ON abs(c.cell_lat - s.lat) <= 0.05 AND abs(c.cell_lon - s.lon) <= 0.05
    GROUP BY hk_station
)

{%- if is_incremental() %},

loaded AS (
    SELECT hk_station, hour_utc
    FROM {{ this }}
    WHERE hour_utc > (SELECT max(hour_utc) FROM {{ this }}) - INTERVAL '{{ var('weather_lookback_days') }}' DAY
)
{%- endif %}

SELECT
    sc.hk_station,
    w.hour_utc,
    w.hashdiff,
    w.load_dts,
    w.record_source,
    w.cell_id,
    w.temperature_2m,
    w.precipitation_mm,
    w.rain_mm,
    w.snowfall_cm,
    w.snow_depth_m,
    w.wind_speed_kmh,
    w.wind_gusts_kmh,
    w.weather_code
FROM {{ ref('stg_openmeteo__weather_hourly') }} AS w
INNER JOIN station_cell AS sc ON sc.cell_id = w.cell_id
{%- if is_incremental() %}
LEFT JOIN loaded AS l ON l.hk_station = sc.hk_station AND l.hour_utc = w.hour_utc
WHERE l.hk_station IS NULL
    AND w.hour_utc > (SELECT max(hour_utc) FROM {{ this }}) - INTERVAL '{{ var('weather_lookback_days') }}' DAY
{%- endif %}
