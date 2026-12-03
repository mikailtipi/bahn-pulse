-- Which station (main EVA number of the FaSta station number) a facility belongs to.
{%- set src = ref('stg_fasta__facilities') %}
{{ config(post_hook="{{ dv_log_window(ref('stg_fasta__facilities')) }}") }}
{%- set w = dv_load_window(src) %}

{{ dv_link('hk_station_facility', ['hk_station', 'hk_facility'], [
    {'relation': src,
     'columns': {'hk_station_facility': 'hk_station_facility', 'hk_station': 'hk_station', 'hk_facility': 'hk_facility'},
     'where': dv_window_filter(w)},
]) }}
