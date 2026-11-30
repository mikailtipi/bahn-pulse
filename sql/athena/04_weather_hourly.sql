-- Hourly weather per 0.05 degree grid cell (Open-Meteo). A station's cell is the centre of
-- the cell that contains it: round(lat / 0.05) * 0.05, same for lon (see cell_of in
-- bahn_pulse.ingestion.openmeteo). Times are UTC.
CREATE OR REPLACE VIEW weather_hourly AS
WITH calls AS (
    SELECT
        dt,
        CAST(json_extract(line, '$.cell_ids') AS array(varchar)) AS cell_ids,
        CAST(json_extract(line, '$.response') AS array(json)) AS locations
    FROM openmeteo_hourly_raw
),
cells AS (
    SELECT
        c.dt,
        l.cell_id,
        l.loc
    FROM calls AS c
    CROSS JOIN UNNEST(c.cell_ids, c.locations) AS l (cell_id, loc)
)
SELECT
    c.dt,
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
