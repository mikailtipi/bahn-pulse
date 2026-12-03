-- Arrival punctuality by the weather at the station in that hour (Open-Meteo bands, highest
-- DWD warning level valid in that hour) and segment.
SELECT
    coalesce(t.segment, 'unknown') AS segment,
    w.temperature_band,
    w.precipitation_band,
    w.snow_band,
    w.wind_band,
    w.warning_level_name,
    count_if(NOT f.is_cancelled) AS arrivals,
    count_if(NOT f.is_cancelled AND f.is_on_time) AS on_time_arrivals,
    sum(CASE WHEN NOT f.is_cancelled THEN f.delay_min END) AS delay_min_sum,
    count_if(f.is_cancelled) AS cancelled_arrivals
FROM {{ ref('fct_stop_event') }} AS f
INNER JOIN {{ ref('dim_weather_band') }} AS w ON w.weather_band_key = f.weather_band_key
LEFT JOIN {{ ref('dim_train') }} AS t ON t.hk_train = f.hk_train
WHERE f.event_type = 'arr' AND f.is_weather_known
GROUP BY 1, 2, 3, 4, 5, 6
