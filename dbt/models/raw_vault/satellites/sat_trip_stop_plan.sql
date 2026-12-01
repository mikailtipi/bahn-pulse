{#
  The plan of a stop event as OpenBoards shows it: scheduled time and platform, and what runs
  there (category, line, transport type). Changes rarely (timetable changes, replacement buses).
#}
{%- set events = ref('stg_openboards__stop_events') %}
{%- set payload = [
    'event_type', 'time_schedule_utc', 'platform_schedule', 'platform_schedule_ifopt',
    'category', 'journey_number', 'journey_description', 'line_name', 'transport_type',
    'administration_id'
] %}
{{ config(
    partitioned_by=['day(knowledge_ts)'],
    post_hook="{{ dv_log_window(ref('stg_openboards__stop_events')) }}"
) }}
{%- set w = dv_load_window(events) %}

{{ dv_sat(
    hk='hk_trip_stop',
    ts='knowledge_ts',
    payload=payload,
    source={
        'relation': events,
        'columns': {'hk_trip_stop': 'hk_trip_stop', 'knowledge_ts': 'polled_at_utc'},
        'where': dv_window_filter(w),
    },
    hashdiff_expr=hashdiff(payload),
    target_where="knowledge_ts > TIMESTAMP '" ~ w['start'] ~ "' - INTERVAL '3' DAY",
) }}
