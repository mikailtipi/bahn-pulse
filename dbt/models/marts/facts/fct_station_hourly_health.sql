{#
  Periodic snapshot: one row per polled station and UTC hour, also when nothing ran (zero
  counts), so averages over hours are honest. Stop events count in the hour of their planned
  time. Measures:
  - planned / cancelled / on-time / late (>= 6 min) stop events and delay totals;
  - early warning, a bitemporal measure: of the stop events planned in this hour, how many did
    DB already forecast as late at the start of the hour (forecast version valid at hour start,
    fct_delay_forecast_history), versus how many were late in the end.
  Weather of the station and hour, disruption event of the station and day, date and time keys
  in German local time of the hour start.
  Hours are written up to 6 h before the newest final stop event (delayed trains of later hours
  are not final yet) and re-written for 48 h (fact_window), like the other facts.
#}
{{ config(
    materialized='incremental',
    incremental_strategy='append',
    table_type='iceberg',
    on_schema_change='append_new_columns',
    partitioned_by=['day(hour_utc)'],
    pre_hook="{{ fact_delete_window('hour_utc') }}"
) }}
{%- set src = ref('fct_stop_event') %}
{%- if is_incremental() %}
{%- set w = fact_window('hour_utc') %}
{%- else %}
{%- set w = fact_window('final_event_utc', src) %}
{%- endif %}
{%- set unknown = hash_key(['CAST(NULL AS varchar)']) %}

WITH bounds AS (
    SELECT
        date_trunc('hour', TIMESTAMP '{{ w["start"] }}') + INTERVAL '1' HOUR AS first_hour,
        least(
            date_trunc('hour', TIMESTAMP '{{ w["end"] }}'),
            date_trunc('hour', max(final_event_utc)) - INTERVAL '6' HOUR
        ) AS last_hour
    FROM {{ src }}
),

hours AS (
    SELECT h AS hour_utc
    FROM bounds
    CROSS JOIN UNNEST(sequence(first_hour, last_hour, INTERVAL '1' HOUR)) AS t (h)
    WHERE first_hour <= last_hour
),

grid AS (
    SELECT h.hour_utc, s.station_sk, s.hk_station, s.eva_number, s.tier
    FROM hours AS h
    INNER JOIN {{ ref('dim_station') }} AS s
        ON h.hour_utc >= s.valid_from AND h.hour_utc < s.valid_to
    WHERE s.tier IS NOT NULL
),

events AS (
    SELECT
        hk_trip_stop,
        station_sk,
        date_trunc('hour', planned_utc) AS hour_utc,
        event_type,
        is_cancelled,
        is_on_time,
        delay_min,
        final_time_type
    FROM {{ src }}
    WHERE planned_utc >= TIMESTAMP '{{ w["start"] }}' - INTERVAL '1' HOUR
        AND planned_utc < TIMESTAMP '{{ w["end"] }}' + INTERVAL '1' HOUR
        -- planned_utc is not the partition column: bound the partition too
        AND final_event_utc > TIMESTAMP '{{ w["start"] }}' - INTERVAL '1' DAY
        AND final_event_utc <= TIMESTAMP '{{ w["end"] }}' + INTERVAL '2' DAY
),

-- the forecast valid at the start of the planned hour
warned AS (
    SELECT
        e.hk_trip_stop,
        max(f.forecast_delay_min) AS forecast_delay_at_hour_start
    FROM events AS e
    INNER JOIN {{ ref('fct_delay_forecast_history') }} AS f
        ON f.hk_trip_stop = e.hk_trip_stop
        AND f.knowledge_valid_from <= e.hour_utc AND e.hour_utc < f.knowledge_valid_to
    WHERE f.final_event_utc > TIMESTAMP '{{ w["start"] }}' - INTERVAL '1' DAY
        AND f.final_event_utc <= TIMESTAMP '{{ w["end"] }}' + INTERVAL '2' DAY
    GROUP BY e.hk_trip_stop
),

per_hour AS (
    SELECT
        e.station_sk,
        e.hour_utc,
        count(*) AS planned_event_count,
        count_if(e.event_type = 'arr') AS planned_arrival_count,
        count_if(e.event_type = 'dep') AS planned_departure_count,
        count_if(e.is_cancelled) AS cancelled_count,
        count_if(NOT e.is_cancelled AND e.is_on_time) AS on_time_count,
        count_if(NOT e.is_cancelled AND e.delay_min >= 6) AS late_count,
        count_if(e.final_time_type = 'REAL') AS actual_time_count,
        sum(CASE WHEN NOT e.is_cancelled THEN e.delay_min END) AS delay_min_sum,
        max(CASE WHEN NOT e.is_cancelled THEN e.delay_min END) AS max_delay_min,
        count(wn.hk_trip_stop) AS forecast_known_at_hour_start_count,
        count_if(wn.forecast_delay_at_hour_start >= 6) AS forecast_late_at_hour_start_count,
        count_if(wn.forecast_delay_at_hour_start >= 6 AND e.delay_min >= 6) AS forecast_late_and_late_count
    FROM events AS e
    LEFT JOIN warned AS wn
        ON wn.hk_trip_stop = e.hk_trip_stop
    GROUP BY e.station_sk, e.hour_utc
),

weather AS (
    SELECT hk_station, hour_utc, temperature_2m, precipitation_mm, snowfall_cm, wind_gusts_kmh
    FROM {{ ref('sat_station_weather') }}
    WHERE hour_utc >= TIMESTAMP '{{ w["start"] }}' AND hour_utc <= TIMESTAMP '{{ w["end"] }}'
),

warning AS (
    {{ station_warning_hours(w['start'], w['end']) }}
),

disruption_station AS (
    SELECT d.disruption_event_key, d.event_id, d.start_date, d.end_date, s.eva_number
    FROM {{ ref('dim_disruption_event') }} AS d
    CROSS JOIN UNNEST(d.eva_numbers) AS s (eva_number)
),

joined AS (
    SELECT
        g.*,
        {{ to_local('g.hour_utc') }} AS hour_local,
        p.planned_event_count, p.planned_arrival_count, p.planned_departure_count, p.cancelled_count,
        p.on_time_count, p.late_count, p.actual_time_count, p.delay_min_sum, p.max_delay_min,
        p.forecast_known_at_hour_start_count, p.forecast_late_at_hour_start_count, p.forecast_late_and_late_count,
        wx.temperature_2m, wx.precipitation_mm, wx.snowfall_cm, wx.wind_gusts_kmh,
        wx.hk_station IS NOT NULL AS is_weather_known,
        coalesce(wn.warning_level, 0) AS warning_level
    FROM grid AS g
    LEFT JOIN per_hour AS p
        ON p.station_sk = g.station_sk AND p.hour_utc = g.hour_utc
    LEFT JOIN weather AS wx
        ON wx.hk_station = g.hk_station AND wx.hour_utc = g.hour_utc
    LEFT JOIN warning AS wn
        ON wn.hk_station = g.hk_station AND wn.hour_utc = g.hour_utc
),

with_disruption AS (
    SELECT
        j.*,
        ds.disruption_event_key,
        row_number() OVER (PARTITION BY j.station_sk, j.hour_utc ORDER BY ds.event_id) AS disruption_rank
    FROM joined AS j
    LEFT JOIN disruption_station AS ds
        ON ds.eva_number = j.eva_number
        AND CAST(j.hour_local AS date) BETWEEN ds.start_date AND ds.end_date
)

SELECT
    station_sk,
    hour_utc,
    hour_local,
    {{ date_key('hour_local') }} AS date_key,
    {{ time_key('hour_local') }} AS time_key,
    {{ weather_band_key(
        temperature_band('temperature_2m'), precipitation_band('precipitation_mm'),
        snow_band('snowfall_cm'), wind_band('wind_gusts_kmh'), 'warning_level'
    ) }} AS weather_band_key,
    warning_level,
    coalesce(disruption_event_key, {{ unknown }}) AS disruption_event_key,
    tier,
    coalesce(planned_event_count, 0) AS planned_event_count,
    coalesce(planned_arrival_count, 0) AS planned_arrival_count,
    coalesce(planned_departure_count, 0) AS planned_departure_count,
    coalesce(cancelled_count, 0) AS cancelled_count,
    coalesce(on_time_count, 0) AS on_time_count,
    coalesce(late_count, 0) AS late_count,
    coalesce(actual_time_count, 0) AS actual_time_count,
    coalesce(delay_min_sum, 0) AS delay_min_sum,
    max_delay_min,
    coalesce(forecast_known_at_hour_start_count, 0) AS forecast_known_at_hour_start_count,
    coalesce(forecast_late_at_hour_start_count, 0) AS forecast_late_at_hour_start_count,
    coalesce(forecast_late_and_late_count, 0) AS forecast_late_and_late_count,
    is_weather_known,
    CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp) AS loaded_at
FROM with_disruption
WHERE disruption_rank = 1
