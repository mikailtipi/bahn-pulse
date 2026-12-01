-- A train as passengers know it: category + number (e.g. ICE 599). Runs on many days (trips).
{%- set events = ref('stg_openboards__stop_events') %}
{{ config(post_hook="{{ dv_log_window(ref('stg_openboards__stop_events')) }}") }}
{%- set w = dv_load_window(events) %}

{{ dv_hub('hk_train', ['category', 'journey_number'], [
    {'relation': events,
     'columns': {'hk_train': 'hk_train', 'category': 'category', 'journey_number': 'journey_number'},
     'where': dv_window_filter(w)},
]) }}
