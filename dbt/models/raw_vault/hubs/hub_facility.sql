-- Elevators and escalators by DB equipment number (FaSta).
{%- set src = ref('stg_fasta__facilities') %}
{{ config(post_hook="{{ dv_log_window(ref('stg_fasta__facilities')) }}") }}
{%- set w = dv_load_window(src) %}

{{ dv_hub('hk_facility', ['equipment_number'], [
    {'relation': src, 'columns': {'hk_facility': 'hk_facility', 'equipment_number': 'equipment_number'},
     'where': dv_window_filter(w)},
]) }}
