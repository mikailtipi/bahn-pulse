{#
  Hourly weather per 0.05 degree grid cell (Open-Meteo), one row per cell and UTC hour.
  A station's cell: round(lat / 0.05) * 0.05 and the same for lon (cell_of in
  bahn_pulse.ingestion.openmeteo); the Raw Vault maps cells to stations (sat_station_weather).
  Small (~0.6 MB gzip per day): rebuilt on every run. If a day were loaded twice, the newest
  file wins.
#}
{{ config(materialized='table', partitioned_by=['month(hour_utc)']) }}

WITH calls AS (
    SELECT
        dt,
        "$path" AS file_path,
        CAST("$file_modified_time" AT TIME ZONE 'UTC' AS timestamp) AS load_dts,
        CAST(json_extract(line, '$.cell_ids') AS array(varchar)) AS cell_ids,
        CAST(json_extract(line, '$.response') AS array(json)) AS locations
    FROM {{ source('bronze', 'openmeteo_hourly_raw') }}
),

newest_file AS (
    SELECT * FROM calls
    WHERE file_path IN (SELECT max(file_path) FROM calls GROUP BY dt)
),

cells AS (
    SELECT
        c.dt,
        c.load_dts,
        l.cell_id,
        l.loc
    FROM newest_file AS c
    CROSS JOIN UNNEST(c.cell_ids, c.locations) AS l (cell_id, loc)
)

SELECT
    {{ hashdiff([
        'h.temperature_2m', 'h.precipitation_mm', 'h.rain_mm', 'h.snowfall_cm', 'h.snow_depth_m',
        'h.wind_speed_kmh', 'h.wind_gusts_kmh', 'h.weather_code'
    ]) }} AS hashdiff,
    c.load_dts,
    'open-meteo/historical-forecast' AS record_source,
    c.dt AS weather_date,
    c.cell_id,
    CAST(split_part(c.cell_id, '_', 1) AS double) AS cell_lat,
    CAST(split_part(c.cell_id, '_', 2) AS double) AS cell_lon,
    CAST(json_extract_scalar(c.loc, '$.elevation') AS double) AS elevation_m,
    CAST(from_iso8601_timestamp(h.time_utc || ':00Z') AT TIME ZONE 'UTC' AS timestamp) AS hour_utc,
    h.temperature_2m,
    h.precipitation_mm,
    h.rain_mm,
    h.snowfall_cm,
    h.snow_depth_m,
    h.wind_speed_kmh,
    h.wind_gusts_kmh,
    h.weather_code
FROM cells AS c
CROSS JOIN UNNEST(
    CAST(json_extract(c.loc, '$.hourly.time') AS array(varchar)),
    CAST(json_extract(c.loc, '$.hourly.temperature_2m') AS array(double)),
    CAST(json_extract(c.loc, '$.hourly.precipitation') AS array(double)),
    CAST(json_extract(c.loc, '$.hourly.rain') AS array(double)),
    CAST(json_extract(c.loc, '$.hourly.snowfall') AS array(double)),
    CAST(json_extract(c.loc, '$.hourly.snow_depth') AS array(double)),
    CAST(json_extract(c.loc, '$.hourly.wind_speed_10m') AS array(double)),
    CAST(json_extract(c.loc, '$.hourly.wind_gusts_10m') AS array(double)),
    CAST(json_extract(c.loc, '$.hourly.weather_code') AS array(integer))
) AS h (
    time_utc, temperature_2m, precipitation_mm, rain_mm, snowfall_cm, snow_depth_m,
    wind_speed_kmh, wind_gusts_kmh, weather_code
)
