{#
  Trip-level facts from OpenBoards journeyInfo: where the trip starts and ends, when it is
  scheduled to start, and its type (REGULAR, ...).
#}
{%- set events = ref('stg_openboards__stop_events') %}
{%- set payload = ['journey_type', 'origin_eva_number', 'destination_eva_number', 'trip_scheduled_start_utc'] %}
{{ config(
    partitioned_by=['day(knowledge_ts)'],
    post_hook="{{ dv_log_window(ref('stg_openboards__stop_events')) }}"
) }}
{%- set w = dv_load_window(events) %}

{{ dv_sat(
    hk='hk_trip',
    ts='knowledge_ts',
    payload=payload,
    source={
        'relation': events,
        'columns': {'hk_trip': 'hk_trip', 'knowledge_ts': 'polled_at_utc'},
        'where': dv_window_filter(w),
    },
    hashdiff_expr=hashdiff(payload),
    target_where="knowledge_ts > TIMESTAMP '" ~ w['start'] ~ "' - INTERVAL '3' DAY",
) }}
