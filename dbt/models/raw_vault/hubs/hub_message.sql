-- Messages (delay reasons, disruptions, notes, train attributes, quality deviations).
-- OpenBoards message ids are only valid inside one response, so the business key is what the
-- message says: kind + code + cause + German text.
{%- set messages = ref('stg_openboards__messages') %}
{{ config(post_hook="{{ dv_log_window(ref('stg_openboards__messages')) }}") }}
{%- set w = dv_load_window(messages) %}

{{ dv_hub('hk_message', ['message_kind', 'code', 'cause', 'text_de'], [
    {'relation': messages,
     'columns': {'hk_message': 'hk_message', 'message_kind': 'message_kind', 'code': "coalesce(code, '')",
                 'cause': "coalesce(cause, '')", 'text_de': "coalesce(text_de, '')"},
     'where': dv_window_filter(w)},
]) }}
