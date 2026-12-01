-- The core link: a trip calls at a station. Dependent child key event_id
-- (<eva>_<A|D>_<visit>, or an opaque id for rail replacement buses): arrival and departure are
-- separate rows, and a trip that calls at the same station twice (loops) gets one row per visit.
{%- set events = ref('stg_openboards__stop_events') %}
{{ config(post_hook="{{ dv_log_window(ref('stg_openboards__stop_events')) }}") }}
{%- set w = dv_load_window(events) %}

{{ dv_link('hk_trip_stop', ['hk_trip', 'hk_station', 'event_id'], [
    {'relation': events,
     'columns': {'hk_trip_stop': 'hk_trip_stop', 'hk_trip': 'hk_trip', 'hk_station': 'hk_station',
                 'event_id': 'event_id'},
     'where': dv_window_filter(w)},
], target_where="load_dts > TIMESTAMP '" ~ w['start'] ~ "' - INTERVAL '2' DAY") }}
