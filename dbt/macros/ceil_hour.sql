-- The first full hour at or after a timestamp (10:00:00 -> 10:00, 10:00:01 -> 11:00).
{% macro ceil_hour(ts) -%}
CASE WHEN date_trunc('hour', {{ ts }}) = {{ ts }}
    THEN {{ ts }}
    ELSE date_trunc('hour', {{ ts }}) + INTERVAL '1' HOUR
END
{%- endmacro %}
