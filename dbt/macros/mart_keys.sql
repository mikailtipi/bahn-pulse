{#
  Keys and bands of the junk dimensions. Facts compute the same key from their own columns,
  so a fact never needs a lookup join to get its junk dimension key.
#}

{% macro stop_status_key(event_type, final_time_type, is_cancelled, is_additional, is_platform_changed) -%}
{{ hash_key([event_type, final_time_type, is_cancelled, is_additional, is_platform_changed]) }}
{%- endmacro %}


{# Air temperature (°C), hourly. #}
{% macro temperature_band(t) -%}
CASE
    WHEN {{ t }} IS NULL THEN 'unknown'
    WHEN {{ t }} < -5 THEN 'below -5'
    WHEN {{ t }} < 0 THEN '-5 to 0'
    WHEN {{ t }} < 5 THEN '0 to 5'
    WHEN {{ t }} < 15 THEN '5 to 15'
    WHEN {{ t }} < 25 THEN '15 to 25'
    ELSE '25 and above'
END
{%- endmacro %}

{# Precipitation (mm per hour): usual meteorological intensity classes. #}
{% macro precipitation_band(mm) -%}
CASE
    WHEN {{ mm }} IS NULL THEN 'unknown'
    WHEN {{ mm }} < 0.1 THEN 'none'
    WHEN {{ mm }} < 2.5 THEN 'light'
    WHEN {{ mm }} < 7.6 THEN 'moderate'
    ELSE 'heavy'
END
{%- endmacro %}

{# Snowfall (cm per hour). #}
{% macro snow_band(cm) -%}
CASE
    WHEN {{ cm }} IS NULL THEN 'unknown'
    WHEN {{ cm }} > 0 THEN 'snow'
    ELSE 'no snow'
END
{%- endmacro %}

{# Wind gusts (km/h), DWD gust classes (Beaufort 7 / 8 / 9 / 10+). #}
{% macro wind_band(kmh) -%}
CASE
    WHEN {{ kmh }} IS NULL THEN 'unknown'
    WHEN {{ kmh }} < 50 THEN 'below 50'
    WHEN {{ kmh }} < 62 THEN 'gusts 50-61'
    WHEN {{ kmh }} < 75 THEN 'storm 62-74'
    WHEN {{ kmh }} < 89 THEN 'severe storm 75-88'
    ELSE 'hurricane-force 89+'
END
{%- endmacro %}

{% macro weather_band_key(temperature_band, precipitation_band, snow_band, wind_band, warning_level) -%}
{{ hash_key([temperature_band, precipitation_band, snow_band, wind_band, warning_level]) }}
{%- endmacro %}


{# Minutes between knowing a forecast and the event; negative = learnt after the event. #}
{% macro lead_time_bucket(minutes) -%}
CASE
    WHEN {{ minutes }} IS NULL THEN 'unknown'
    WHEN {{ minutes }} < 0 THEN 'after event'
    WHEN {{ minutes }} < 5 THEN '0-5'
    WHEN {{ minutes }} < 15 THEN '5-15'
    WHEN {{ minutes }} < 30 THEN '15-30'
    WHEN {{ minutes }} < 60 THEN '30-60'
    WHEN {{ minutes }} < 120 THEN '60-120'
    ELSE '120+'
END
{%- endmacro %}
