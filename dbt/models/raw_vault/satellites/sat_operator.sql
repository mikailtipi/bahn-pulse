-- Operator code and name per OpenBoards administration id (e.g. 800528 = DB Regio AG S-Bahn Rhein-Main).
{%- set src = ref('stg_openboards__administrations') %}
{%- set payload = ['administration_id', 'operator_code', 'operator_name', 'company_name'] %}
{{ config(post_hook="{{ dv_log_window(ref('stg_openboards__administrations')) }}") }}
{%- set w = dv_load_window(src) %}

{{ dv_sat(
    hk='hk_operator',
    ts='knowledge_ts',
    payload=payload,
    source={
        'relation': src,
        'columns': {'hk_operator': 'hk_operator', 'hashdiff': 'hashdiff', 'knowledge_ts': 'polled_at_utc'},
        'where': dv_window_filter(w),
    },
) }}
