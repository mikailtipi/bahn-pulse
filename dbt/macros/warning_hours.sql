{#
  Highest DWD warning level per station (hk_station = EVA number) and UTC hour, for hours in
  [from_ts, to_ts] (timestamp literal texts). An hour counts when the warning was valid at any
  time in it (bv_station_weather_warning). Used as a CTE body; join on hk_station + hour_utc.
#}
{% macro station_warning_hours(from_ts, to_ts) -%}
    SELECT w.hk_station, h.hour_utc, max(w.severity_level) AS warning_level
    FROM {{ ref('bv_station_weather_warning') }} AS w
    CROSS JOIN UNNEST(sequence(
        date_trunc('hour', greatest(w.valid_from, TIMESTAMP '{{ from_ts }}')),
        date_trunc('hour', least(w.valid_to - INTERVAL '1' SECOND, TIMESTAMP '{{ to_ts }}')),
        INTERVAL '1' HOUR
    )) AS h (hour_utc)
    WHERE w.valid_to > TIMESTAMP '{{ from_ts }}'
        AND w.valid_from <= TIMESTAMP '{{ to_ts }}'
    GROUP BY w.hk_station, h.hour_utc
{%- endmacro %}
