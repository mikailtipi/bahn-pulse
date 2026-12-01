-- Operators by OpenBoards administration id (e.g. 80 = DB Fernverkehr, R4RH).
{%- set events = ref('stg_openboards__stop_events') %}
{{ config(post_hook="{{ dv_log_window(ref('stg_openboards__stop_events')) }}") }}
{%- set w = dv_load_window(events) %}

{{ dv_hub('hk_operator', ['administration_id'], [
    {'relation': events, 'columns': {'hk_operator': 'hk_operator', 'administration_id': 'administration_id'},
     'where': dv_window_filter(w)},
]) }}
