{#
  Accumulating snapshot: one row per trip, rewritten while the trip runs. Each run recomputes
  every trip whose newest final stop event lies in the run window (delete + insert on
  last_event_utc), from all of its stop events (a trip spans less than a day; two days are read).
  Milestones: first known, planned / actual departure at the first stop, planned / actual
  arrival at the last stop; plus delay and cancellation summaries along the way.
  lifecycle_status: running (more stops may still come), completed, cancelled (every stop).
  A trip counts as finished once no stop of it is newer than 12 h before the newest event in
  fct_stop_event (stop events only reach the fact once they are final).
#}
{{ config(
    materialized='incremental',
    incremental_strategy='append',
    table_type='iceberg',
    partitioned_by=['day(last_event_utc)'],
    pre_hook="{{ fact_delete_window('last_event_utc') }}"
) }}
{%- set src = ref('fct_stop_event') %}
{%- if is_incremental() %}
{%- set w = fact_window('last_event_utc') %}
{%- else %}
{%- set w = fact_window('final_event_utc', src) %}
{%- endif %}

WITH events AS (
    SELECT *
    FROM {{ src }}
    WHERE final_event_utc > TIMESTAMP '{{ w["start"] }}' - INTERVAL '2' DAY
        AND final_event_utc <= TIMESTAMP '{{ w["end"] }}'
),

source_end AS (
    SELECT max(final_event_utc) AS newest FROM {{ src }}
),

trips AS (
    SELECT
        hk_trip,
        max_by(hk_train, final_event_utc) AS hk_train,
        max_by(hk_line, final_event_utc) AS hk_line,
        max_by(hk_operator, final_event_utc) AS hk_operator,
        max_by(origin_station_sk, final_event_utc) AS origin_station_sk,
        max_by(destination_station_sk, final_event_utc) AS destination_station_sk,
        min(first_seen_ts) AS first_known_ts,
        -- first stop: earliest planned departure; last stop: latest planned arrival
        min_by(station_sk, planned_utc) FILTER (WHERE event_type = 'dep') AS first_stop_station_sk,
        min(planned_utc) FILTER (WHERE event_type = 'dep') AS planned_departure_utc,
        min_by(actual_utc, planned_utc) FILTER (WHERE event_type = 'dep') AS actual_departure_utc,
        min_by(delay_min, planned_utc) FILTER (WHERE event_type = 'dep') AS departure_delay_min,
        min_by(planned_local, planned_utc) FILTER (WHERE event_type = 'dep') AS planned_departure_local,
        max_by(station_sk, planned_utc) FILTER (WHERE event_type = 'arr') AS last_stop_station_sk,
        max(planned_utc) FILTER (WHERE event_type = 'arr') AS planned_arrival_utc,
        max_by(actual_utc, planned_utc) FILTER (WHERE event_type = 'arr') AS actual_arrival_utc,
        max_by(delay_min, planned_utc) FILTER (WHERE event_type = 'arr') AS arrival_delay_min,
        max_by(final_time_type, planned_utc) FILTER (WHERE event_type = 'arr') AS arrival_time_type,
        max(delay_min) AS max_delay_min,
        avg(delay_min) FILTER (WHERE event_type = 'arr') AS avg_arrival_delay_min,
        count(*) AS stop_event_count,
        count(*) FILTER (WHERE event_type = 'arr') AS arrival_count,
        count_if(is_cancelled) AS cancelled_event_count,
        count_if(event_type = 'arr' AND is_on_time AND NOT is_cancelled) AS on_time_arrival_count,
        min(final_event_utc) AS first_event_utc,
        max(final_event_utc) AS last_event_utc
    FROM events
    GROUP BY hk_trip
)

SELECT
    t.hk_trip,
    t.hk_train,
    t.hk_line,
    t.hk_operator,
    t.origin_station_sk,
    t.destination_station_sk,
    t.first_stop_station_sk,
    t.last_stop_station_sk,
    {{ date_key('t.planned_departure_local') }} AS date_key,
    t.first_known_ts,
    t.planned_departure_utc,
    t.actual_departure_utc,
    t.departure_delay_min,
    t.planned_arrival_utc,
    t.actual_arrival_utc,
    t.arrival_delay_min,
    t.arrival_time_type,
    t.arrival_delay_min < 6 AS is_on_time_at_destination,
    t.max_delay_min,
    t.avg_arrival_delay_min,
    t.stop_event_count,
    t.arrival_count,
    t.cancelled_event_count,
    t.on_time_arrival_count,
    t.cancelled_event_count = t.stop_event_count AS is_fully_cancelled,
    t.cancelled_event_count > 0 AND t.cancelled_event_count < t.stop_event_count AS is_partially_cancelled,
    CASE
        WHEN t.last_event_utc > se.newest - INTERVAL '12' HOUR THEN 'running'
        WHEN t.cancelled_event_count = t.stop_event_count THEN 'cancelled'
        ELSE 'completed'
    END AS lifecycle_status,
    t.first_event_utc,
    t.last_event_utc,
    CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp) AS loaded_at
FROM trips AS t
CROSS JOIN source_end AS se
WHERE t.last_event_utc > TIMESTAMP '{{ w["start"] }}'
    AND t.last_event_utc <= TIMESTAMP '{{ w["end"] }}'
