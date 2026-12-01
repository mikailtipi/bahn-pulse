-- Lines (e.g. RB10, S8). Long-distance trains (ICE, IC) have no line name: no hub row, the
-- links carry the unknown key instead.
{%- set events = ref('stg_openboards__stop_events') %}
{{ config(post_hook="{{ dv_log_window(ref('stg_openboards__stop_events')) }}") }}
{%- set w = dv_load_window(events) %}

{{ dv_hub('hk_line', ['line_name'], [
    {'relation': events, 'columns': {'hk_line': 'hk_line', 'line_name': 'line_name'},
     'where': dv_window_filter(w)},
]) }}
