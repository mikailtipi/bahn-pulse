-- Stations by EVA number, from OpenBoards events and the StaDa station list.
{%- set events = ref('stg_openboards__stop_events') %}
{{ config(post_hook="{{ dv_log_window(ref('stg_openboards__stop_events')) }}") }}
{%- set w = dv_load_window(events) %}

{{ dv_hub('hk_station', ['eva_number'], [
    {'relation': events, 'columns': {'hk_station': 'hk_station', 'eva_number': 'eva_number'},
     'where': dv_window_filter(w)},
    {'relation': ref('stg_stada__stations'), 'columns': {'hk_station': 'hk_station', 'eva_number': 'eva_number'},
     'where': 'true'},
]) }}
