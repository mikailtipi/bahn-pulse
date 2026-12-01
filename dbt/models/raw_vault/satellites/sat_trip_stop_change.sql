{#
  The star of the project: every version of DB's live state of a stop event (forecast or actual
  time, time type, platform, cancelled), one row each time it changed.

  knowledge_ts = poll time (OpenBoards has no publish time), so knowledge time is known to the
  poll interval of the station's tier (2 / 10 / 60 min). A version is valid from its
  knowledge_ts until the next version's knowledge_ts (bitemporal: event time = time_utc).
  Raw values only; delays and forecast errors are business rules (Business Vault, step 14).
#}
{%- set events = ref('stg_openboards__stop_events') %}
{{ config(
    partitioned_by=['day(knowledge_ts)'],
    post_hook="{{ dv_log_window(ref('stg_openboards__stop_events')) }}"
) }}
{%- set w = dv_load_window(events) %}

{{ dv_sat(
    hk='hk_trip_stop',
    ts='knowledge_ts',
    payload=['event_type', 'time_utc', 'time_type', 'cancelled', 'additional', 'platform', 'platform_ifopt', 'tier', 'run_id'],
    source={
        'relation': events,
        'columns': {'hk_trip_stop': 'hk_trip_stop', 'hashdiff': 'hashdiff_change', 'knowledge_ts': 'polled_at_utc'},
        'where': dv_window_filter(w),
    },
    target_where="knowledge_ts > TIMESTAMP '" ~ w['start'] ~ "' - INTERVAL '3' DAY",
) }}
