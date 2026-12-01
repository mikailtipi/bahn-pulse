-- One trip = one journey of a train on one day; business key: OpenBoards journeyId (<yyyymmdd>-<uuid>).
{%- set events = ref('stg_openboards__stop_events') %}
{{ config(post_hook="{{ dv_log_window(ref('stg_openboards__stop_events')) }}") }}
{%- set w = dv_load_window(events) %}

{{ dv_hub('hk_trip', ['journey_id'], [
    {'relation': events, 'columns': {'hk_trip': 'hk_trip', 'journey_id': 'journey_id'},
     'where': dv_window_filter(w)},
], target_where="load_dts > TIMESTAMP '" ~ w['start'] ~ "' - INTERVAL '2' DAY") }}
