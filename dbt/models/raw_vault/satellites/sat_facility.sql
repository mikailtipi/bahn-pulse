-- What a facility is: type, description (e.g. "zu Gleis 6/7"), station, operator, position.
{%- set src = ref('stg_fasta__facilities') %}
{%- set payload = ['equipment_number', 'facility_type', 'description', 'station_number', 'operator_name', 'lon', 'lat'] %}
{{ config(post_hook="{{ dv_log_window(ref('stg_fasta__facilities')) }}") }}
{%- set w = dv_load_window(src) %}

{{ dv_sat(
    hk='hk_facility',
    ts='knowledge_ts',
    payload=payload,
    source={
        'relation': src,
        'columns': {'hk_facility': 'hk_facility', 'hashdiff': 'hashdiff_facility', 'knowledge_ts': 'polled_at_utc'},
        'where': dv_window_filter(w),
    },
) }}
