-- Which messages were shown for a stop event (delay reasons, disruptions, ...). First time seen
-- only: when a message disappears again is not tracked yet (that would be an effectivity
-- satellite).
{%- set events = ref('stg_openboards__stop_events') %}
{%- set messages = ref('stg_openboards__messages') %}
{{ config(post_hook="{{ dv_log_window(ref('stg_openboards__stop_events')) }}") }}
{%- set w = dv_load_window(events) %}

{%- set stop_messages %}
(
    SELECT
        {{ hash_key([
            'e.journey_id', 'e.eva_number', 'e.event_id',
            'm.message_kind', 'm.code', 'm.cause', 'm.text_de'
        ]) }} AS hk_stop_message,
        e.hk_trip_stop,
        m.hk_message,
        e.load_dts,
        e.record_source
    FROM {{ events }} AS e
    CROSS JOIN UNNEST(e.message_ids) AS u (message_id)
    INNER JOIN {{ messages }} AS m
        ON m.call_id = e.call_id AND m.message_id = u.message_id
    WHERE {{ dv_window_filter(w, 'e.polled_at_utc') }}
        AND {{ dv_window_filter(w, 'm.polled_at_utc') }}
)
{%- endset %}

{{ dv_link('hk_stop_message', ['hk_trip_stop', 'hk_message'], [
    {'relation': stop_messages,
     'columns': {'hk_stop_message': 'hk_stop_message', 'hk_trip_stop': 'hk_trip_stop',
                 'hk_message': 'hk_message'},
     'where': 'true'},
], target_where="load_dts > TIMESTAMP '" ~ w['start'] ~ "' - INTERVAL '2' DAY") }}
