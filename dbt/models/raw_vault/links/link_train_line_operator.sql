-- Which line and operator a train runs for. hk_line is the unknown key (hash_key of NULL) for
-- trains without a line name (ICE, IC).
{%- set events = ref('stg_openboards__stop_events') %}
{{ config(post_hook="{{ dv_log_window(ref('stg_openboards__stop_events')) }}") }}
{%- set w = dv_load_window(events) %}

{{ dv_link('hk_train_line_operator', ['hk_train', 'hk_line', 'hk_operator'], [
    {'relation': events,
     'columns': {'hk_train_line_operator': 'hk_train_line_operator', 'hk_train': 'hk_train',
                 'hk_line': 'hk_line', 'hk_operator': 'hk_operator'},
     'where': dv_window_filter(w)},
]) }}
