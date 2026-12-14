{#
  Point-in-time table of stop events: for every full UTC hour of an event's life, which
  satellite versions were the latest known ones. "What did the network look like at 08:00,
  as far as DB had told us by then?" becomes an equi-join instead of a range join:

      pit JOIN sat_trip_stop_change c
          ON c.hk_trip_stop = pit.hk_trip_stop AND c.knowledge_ts = pit.sat_trip_stop_change_ts

  Grain: stop event x snapshot hour. Snapshots run from the first hour after the event was
  first seen to the first hour after both its final time and its last change: after that
  nothing changes any more. Version pointers are knowledge_ts values (the version key of the
  OpenBoards satellites). Every snapshot has all three pointers: plan, change and trip label
  all come from the same first poll.

  Built from final events only (bsat_forecast_error, which has every version with its
  knowledge_valid_to), so a stop event is written once, complete. Window: final_event_utc of
  bsat_stop_delay; the 1 h window overlap is removed by NOT EXISTS.
#}
{%- set src = ref('bsat_stop_delay') %}
{{ config(
    materialized='incremental',
    incremental_strategy='append',
    partitioned_by=['day(snapshot_ts)'],
    post_hook="{{ dv_log_window(ref('bsat_stop_delay'), 'final_event_utc', 24) }}"
) }}
{%- set w = dv_load_window(src, 'final_event_utc', 24) %}
{%- set read_from = "TIMESTAMP '" ~ w['start'] ~ "' - INTERVAL '1' DAY" %}
{%- set read_to = "TIMESTAMP '" ~ w['end'] ~ "' + INTERVAL '3' HOUR" %}
{#- plan and label versions can be older than the window start minus one day: a stop event of
    a trip that runs overnight is first seen > 1 day before it is final, and the trip label is
    written at the trip's first poll, hours before this stop appears (2026-12-14 incident) #}
{%- set sat_read_from = "TIMESTAMP '" ~ w['start'] ~ "' - INTERVAL '" ~ var('pit_sat_lookback_days') ~ "' DAY" %}
{%- set in_window = 'false' if w['empty'] else
    "final_event_utc > TIMESTAMP '" ~ w['start'] ~ "' AND final_event_utc <= TIMESTAMP '" ~ w['end'] ~ "'" %}

WITH versions AS (
    SELECT
        hk_trip_stop,
        knowledge_ts,
        {{ ceil_hour('knowledge_ts') }} AS first_snapshot,
        CASE
            WHEN knowledge_valid_to IS NULL
                THEN {{ ceil_hour('greatest(knowledge_ts, final_event_utc)') }}
            ELSE {{ ceil_hour('knowledge_valid_to') }} - INTERVAL '1' HOUR
        END AS last_snapshot
    FROM {{ ref('bsat_forecast_error') }}
    WHERE {{ in_window }}
),

-- each snapshot hour falls into exactly one version: knowledge_ts <= snapshot < valid_to
snapshots AS (
    SELECT
        v.hk_trip_stop,
        s.snapshot_ts,
        v.knowledge_ts AS sat_trip_stop_change_ts
    FROM versions AS v
    CROSS JOIN UNNEST(sequence(v.first_snapshot, v.last_snapshot, INTERVAL '1' HOUR)) AS s (snapshot_ts)
    WHERE v.first_snapshot <= v.last_snapshot
),

keyed AS (
    SELECT s.*, l.hk_trip, l.hk_station
    FROM snapshots AS s
    INNER JOIN {{ ref('link_trip_stop') }} AS l
        ON l.hk_trip_stop = s.hk_trip_stop
    WHERE l.load_dts > {{ read_from }} - INTERVAL '1' DAY
),

-- plan version as of each snapshot (a plan row sorts before a snapshot at the same time)
with_plan AS (
    SELECT
        *,
        last_value(plan_ts) IGNORE NULLS OVER (
            PARTITION BY hk_trip_stop ORDER BY ts, is_snapshot
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS sat_trip_stop_plan_ts
    FROM (
        SELECT
            hk_trip_stop, hk_trip, hk_station, snapshot_ts AS ts, true AS is_snapshot,
            sat_trip_stop_change_ts, CAST(NULL AS timestamp) AS plan_ts
        FROM keyed
        UNION ALL
        SELECT
            hk_trip_stop, NULL, NULL, knowledge_ts, false,
            NULL, knowledge_ts
        FROM {{ ref('sat_trip_stop_plan') }}
        WHERE {{ 'false' if w['empty'] else 'knowledge_ts > ' ~ sat_read_from ~ ' AND knowledge_ts <= ' ~ read_to }}
    )
),

-- trip label version as of each snapshot (keyed by trip, not by stop event)
with_label AS (
    SELECT
        *,
        last_value(label_ts) IGNORE NULLS OVER (
            PARTITION BY hk_trip ORDER BY ts, is_snapshot
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS sat_trip_label_ts
    FROM (
        SELECT
            hk_trip_stop, hk_trip, hk_station, ts, true AS is_snapshot,
            sat_trip_stop_change_ts, sat_trip_stop_plan_ts, CAST(NULL AS timestamp) AS label_ts
        FROM with_plan
        WHERE is_snapshot
        UNION ALL
        SELECT
            NULL, hk_trip, NULL, knowledge_ts, false,
            NULL, NULL, knowledge_ts
        FROM {{ ref('sat_trip_label') }}
        WHERE {{ 'false' if w['empty'] else 'knowledge_ts > ' ~ sat_read_from ~ ' AND knowledge_ts <= ' ~ read_to }}
    )
)

SELECT
    hk_trip_stop,
    hk_trip,
    hk_station,
    ts AS snapshot_ts,
    sat_trip_stop_change_ts,
    sat_trip_stop_plan_ts,
    sat_trip_label_ts,
    CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp) AS load_dts,
    'bv:pit_trip_stop' AS record_source
FROM with_label AS p
WHERE is_snapshot
{%- if is_incremental() %}
    AND NOT EXISTS (
        SELECT 1 FROM {{ this }} AS t
        WHERE t.hk_trip_stop = p.hk_trip_stop
            AND t.snapshot_ts > {{ read_from }}
    )
{%- endif %}
