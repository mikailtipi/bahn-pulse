{#
  Whether a facility works: state ACTIVE / INACTIVE / UNKNOWN, DB's explanation and the
  announced resume date. A new row on every change, so outages have a start and an end.
  knowledge_ts = FaSta poll time (every 15 min): an outage is known to have started at most
  15 minutes before its first INACTIVE row.
#}
{%- set src = ref('stg_fasta__facilities') %}
{%- set payload = ['state', 'state_explanation', 'operational_resume_date'] %}
{{ config(post_hook="{{ dv_log_window(ref('stg_fasta__facilities')) }}") }}
{%- set w = dv_load_window(src) %}

{{ dv_sat(
    hk='hk_facility',
    ts='knowledge_ts',
    payload=payload,
    source={
        'relation': src,
        'columns': {'hk_facility': 'hk_facility', 'hashdiff': 'hashdiff_status', 'knowledge_ts': 'polled_at_utc'},
        'where': dv_window_filter(w),
    },
) }}
