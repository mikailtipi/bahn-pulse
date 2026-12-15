{#
  Every forecast version of the stop events that became final in window `w`, with the
  event's final state on each row. Shared by bsat_stop_delay and bsat_forecast_error.

  window `w` is on knowledge time of sat_trip_stop_change (dv_load_window). An event is final
  ("settled") once its latest known time is var('bv_settle_hours') older than the newest poll:
  OpenBoards boards reach at most 1 h into the past, so no poll can change it any more.
  Events are taken whose final time lies in (w.start, w.end] minus the settle hours, so every
  event is processed once (the 1 h window overlap is removed by the models' NOT EXISTS).
  NOT EXISTS looks back var('bv_dedup_lookback_hours') (72) on the target: DB sometimes sends a
  REAL time exactly 24 h before the plan and corrects it later, which moves the final time into a
  later window; the event stays as first written (insert-only), with its delay out of range
  (tested in tests/plausibility).
  Known gap: an event DB first shows after it was already final here is never loaded
  (1 of 2.7M events on 2026-11-26..28: a cancelled stop listed two days late).

  Final state (honesty note in README):
  - final time = the last REAL (actual) version; without any REAL version the last version
    (PREVIEW forecast or plain SCHEDULE) stands in, flagged by final_time_type;
  - cancelled = the last version's flag; a cancelled event has no final delay.
  The scheduled time comes from sat_trip_stop_plan as of each version's knowledge time.

  Athena re-reads a CTE for every reference, so everything is window functions in one pass.
  The read range starts var('bv_read_lookback_days') (3) before the window. Most events' versions
  span < 7 h, but some are listed more than a day ahead (2026-12-14: a second visit of a trip,
  `<eva>_D_2`, first seen 26 h before its time); with a 1-day range their plan was missed and
  the delay was NULL.
#}
{% macro bv_stop_versions(w) %}
{%- set settle = var('bv_settle_hours') %}
{%- set read_from = "TIMESTAMP '" ~ w['start'] ~ "' - INTERVAL '" ~ settle ~ "' HOUR - INTERVAL '" ~ var('bv_read_lookback_days') ~ "' DAY" %}
{%- set read_to = "TIMESTAMP '" ~ w['end'] ~ "'" %}
WITH versions AS (
    SELECT
        hk_trip_stop, knowledge_ts, false AS is_plan,
        event_type, time_utc, time_type, cancelled, additional, platform, tier,
        CAST(NULL AS timestamp) AS time_schedule_utc,
        CAST(NULL AS varchar) AS platform_schedule
    FROM {{ ref('sat_trip_stop_change') }}
    WHERE {{ 'false' if w['empty'] else 'knowledge_ts > ' ~ read_from ~ ' AND knowledge_ts <= ' ~ read_to }}
    UNION ALL
    SELECT
        hk_trip_stop, knowledge_ts, true AS is_plan,
        NULL, NULL, NULL, NULL, NULL, NULL, NULL,
        time_schedule_utc,
        platform_schedule
    FROM {{ ref('sat_trip_stop_plan') }}
    WHERE {{ 'false' if w['empty'] else 'knowledge_ts > ' ~ read_from ~ ' AND knowledge_ts <= ' ~ read_to }}
),

-- the plan valid at each version (a plan row sorts before a change row of the same poll)
with_plan AS (
    SELECT
        *,
        last_value(time_schedule_utc) IGNORE NULLS OVER (
            PARTITION BY hk_trip_stop ORDER BY knowledge_ts, is_plan DESC
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS schedule_utc,
        last_value(platform_schedule) IGNORE NULLS OVER (
            PARTITION BY hk_trip_stop ORDER BY knowledge_ts, is_plan DESC
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS planned_platform
    FROM versions
),

changes AS (
    SELECT
        hk_trip_stop, knowledge_ts, event_type, time_utc, time_type, cancelled, additional,
        platform, tier, schedule_utc, planned_platform,
        -- the final version: the last REAL one, else the last one
        to_unixtime(knowledge_ts) + CASE WHEN time_type = 'REAL' THEN 1e10 ELSE 0 END AS final_key
    FROM with_plan
    WHERE NOT is_plan
),

events AS (
    SELECT
        *,
        row_number() OVER (PARTITION BY hk_trip_stop ORDER BY knowledge_ts) AS version_no,
        count(*) OVER (PARTITION BY hk_trip_stop) AS version_count,
        lead(knowledge_ts) OVER (PARTITION BY hk_trip_stop ORDER BY knowledge_ts) AS knowledge_valid_to,
        max_by(time_utc, final_key) OVER (PARTITION BY hk_trip_stop) AS final_time_utc,
        max_by(time_type, final_key) OVER (PARTITION BY hk_trip_stop) AS final_time_type,
        max_by(schedule_utc, final_key) OVER (PARTITION BY hk_trip_stop) AS final_schedule_utc,
        max_by(cancelled, knowledge_ts) OVER (PARTITION BY hk_trip_stop) AS final_cancelled,
        max_by(platform, knowledge_ts) OVER (PARTITION BY hk_trip_stop) AS final_platform,
        max_by(tier, knowledge_ts) OVER (PARTITION BY hk_trip_stop) AS final_tier,
        min(knowledge_ts) OVER (PARTITION BY hk_trip_stop) AS first_seen_ts
    FROM changes
),

settled AS (
    SELECT
        *,
        coalesce(final_time_utc, final_schedule_utc) AS final_event_utc
    FROM events
)

SELECT
    *,
    date_diff('second', schedule_utc, time_utc) / 60.0 AS delay_min,
    CASE WHEN NOT final_cancelled
        THEN date_diff('second', final_schedule_utc, final_time_utc) / 60.0
    END AS final_delay_min
FROM settled
WHERE {% if w['empty'] %}false{% else %}final_event_utc > TIMESTAMP '{{ w["start"] }}' - INTERVAL '{{ settle }}' HOUR
    AND final_event_utc <= TIMESTAMP '{{ w["end"] }}' - INTERVAL '{{ settle }}' HOUR{% endif %}
{% endmacro %}
