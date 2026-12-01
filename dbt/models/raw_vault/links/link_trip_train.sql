-- Which train (category + number) runs a trip.
{%- set events = ref('stg_openboards__stop_events') %}
{{ config(post_hook="{{ dv_log_window(ref('stg_openboards__stop_events')) }}") }}
{%- set w = dv_load_window(events) %}

{{ dv_link('hk_trip_train', ['hk_trip', 'hk_train'], [
    {'relation': events,
     'columns': {'hk_trip_train': 'hk_trip_train', 'hk_trip': 'hk_trip', 'hk_train': 'hk_train'},
     'where': dv_window_filter(w)},
], target_where="load_dts > TIMESTAMP '" ~ w['start'] ~ "' - INTERVAL '2' DAY") }}
