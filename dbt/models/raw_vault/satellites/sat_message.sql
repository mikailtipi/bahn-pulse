-- Descriptive parts of a message that are not its business key.
{%- set messages = ref('stg_openboards__messages') %}
{%- set payload = ['text_short_de', 'display_priority', 'disruption_id'] %}
{{ config(post_hook="{{ dv_log_window(ref('stg_openboards__messages')) }}") }}
{%- set w = dv_load_window(messages) %}

{{ dv_sat(
    hk='hk_message',
    ts='knowledge_ts',
    payload=payload,
    source={
        'relation': messages,
        'columns': {'hk_message': 'hk_message', 'knowledge_ts': 'polled_at_utc'},
        'where': dv_window_filter(w),
    },
    hashdiff_expr=hashdiff(payload),
) }}
