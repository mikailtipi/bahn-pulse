{#
  Junk dimension of weather conditions at a station in an hour: temperature, precipitation,
  snow and wind gust bands (macros/mart_keys.sql, from Open-Meteo hourly data) and the DWD
  warning level (0 = none, 1 minor, 2 moderate, 3 severe, 4 extreme: the highest DWD warning
  valid at the station in that hour, bv_station_weather_warning). Every combination is a row,
  so any fact row finds
  its key: weather_band_key(temperature_band(t), ...).
#}
WITH combos AS (
    SELECT *
    FROM UNNEST(ARRAY['below -5', '-5 to 0', '0 to 5', '5 to 15', '15 to 25', '25 and above', 'unknown'])
        AS a (temperature_band)
    CROSS JOIN UNNEST(ARRAY['none', 'light', 'moderate', 'heavy', 'unknown']) AS b (precipitation_band)
    CROSS JOIN UNNEST(ARRAY['no snow', 'snow', 'unknown']) AS c (snow_band)
    CROSS JOIN UNNEST(ARRAY['below 50', 'gusts 50-61', 'storm 62-74', 'severe storm 75-88', 'hurricane-force 89+', 'unknown'])
        AS d (wind_band)
    CROSS JOIN UNNEST(ARRAY[0, 1, 2, 3, 4]) AS e (warning_level)
)

SELECT
    {{ weather_band_key('temperature_band', 'precipitation_band', 'snow_band', 'wind_band', 'warning_level') }}
        AS weather_band_key,
    temperature_band,
    precipitation_band,
    snow_band,
    wind_band,
    warning_level,
    CASE warning_level WHEN 0 THEN 'none' WHEN 1 THEN 'minor' WHEN 2 THEN 'moderate' WHEN 3 THEN 'severe' ELSE 'extreme' END
        AS warning_level_name,
    temperature_band IN ('below -5', '-5 to 0') OR snow_band = 'snow' AS is_winter_weather,
    precipitation_band = 'heavy' OR wind_band IN ('storm 62-74', 'severe storm 75-88', 'hurricane-force 89+')
        OR warning_level >= 3 AS is_severe_weather
FROM combos
