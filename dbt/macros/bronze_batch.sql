{#
  Hour batches over a bronze table partitioned by dt=YYYY-MM-DD / hour=HH.

  Bronze is append-only and a file lands in the hour its poll started. An hour is complete once
  every loader run that started in it has written its file; the slowest run (tier 3 shard at :50)
  ends a few minutes after the hour, so we wait `bronze_settle_minutes` after the hour ends.

  First run: from var(start_var) (default 'openboards_start'; FaSta has 'fasta_start').
  Later runs: the hour after the newest one in the target table. At most var('bronze_max_hours') hours per run, so one run never scans more
  than about that many hours of raw JSON (one OpenBoards day is ~1.1 GB; the workgroup caps a
  query at 10 GB). A backfill is just several runs in a row.
#}

{% macro bronze_hour_batch(start_var='openboards_start') %}
  {% set dtm = modules.datetime %}
  {% set fmt = '%Y-%m-%d-%H' %}
  {% set one_hour = dtm.timedelta(hours=1) %}

  {% if not execute %}
    {{ return({'start': '1970-01-01-00', 'end': '1970-01-01-00', 'empty': true}) }}
  {% endif %}

  {% if is_incremental() %}
    {% set last = run_query(
        "SELECT max(bronze_dt || '-' || bronze_hour) FROM " ~ this
    ).columns[0].values()[0] %}
  {% else %}
    {% set last = none %}
  {% endif %}

  {% if last %}
    {% set start = dtm.datetime.strptime(last, fmt) + one_hour %}
  {% else %}
    {% set start = dtm.datetime.strptime(var(start_var), fmt) %}
  {% endif %}

  {% set now = dtm.datetime.utcnow() %}
  {% set settled = now - dtm.timedelta(minutes=60 + var('bronze_settle_minutes')) %}
  {% set last_complete = settled.replace(minute=0, second=0, microsecond=0) %}
  {% set capped = start + one_hour * (var('bronze_max_hours') - 1) %}
  {% set end = [capped, last_complete] | min %}

  {% do log('bronze batch for ' ~ this ~ ': ' ~ start.strftime(fmt) ~ ' .. ' ~ end.strftime(fmt), info=true) %}
  {{ return({'start': start.strftime(fmt), 'end': end.strftime(fmt), 'empty': start > end}) }}
{% endmacro %}


{# WHERE condition on dt/hour for a batch; partition projection prunes everything else. #}
{% macro bronze_hour_filter(batch) -%}
  {%- set s = batch['start'] -%}
  {%- set e = batch['end'] -%}
  {%- if batch['empty'] -%}
    false
  {%- else -%}
    dt BETWEEN '{{ s[:10] }}' AND '{{ e[:10] }}'
    AND dt || '-' || hour BETWEEN '{{ s }}' AND '{{ e }}'
  {%- endif -%}
{%- endmacro %}
