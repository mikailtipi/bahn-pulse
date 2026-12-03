{#
  Transaction fact: one row per stop event (a trip's arrival or departure at a station) in its
  final state (bsat_stop_delay: actual time if DB reported one, else the last forecast; see
  final_time_type). Every dimension key is resolved here:
  - station_sk: dim_station version valid at the event; origin / destination are the same
    dimension in other roles (from the trip's journeyInfo, sat_trip_label);
  - date_key / time_key: planned time in German local time (punctuality is reported per
    planned day);
  - hk_delay_reason: the latest DB cause code shown for the stop (delay_reason_count says how
    many there were); weather_band_key: station weather in the event's UTC hour, including
    the highest DWD warning level valid at the station in that hour (bv_station_weather_warning);
  - disruption_event_key: the station is part of a construction / strike event on that day.
  Delete + insert over the last 48 h (macros/fact_window.sql), because weather for the
  previous day arrives once a day: is_weather_known turns true on a later run.
#}
{%- set src = ref('bsat_stop_delay') %}
{{ config(
    materialized='incremental',
    incremental_strategy='append',
    table_type='iceberg',
    on_schema_change='append_new_columns',
    partitioned_by=['day(final_event_utc)'],
    pre_hook="{{ fact_delete_window('final_event_utc') }}"
) }}
{%- set w = fact_window('final_event_utc', src) %}
{%- set ctx_from = "TIMESTAMP '" ~ w['start'] ~ "' - INTERVAL '2' DAY" %}
{%- set unknown = hash_key(['CAST(NULL AS varchar)']) %}

WITH events AS (
    SELECT *
    FROM {{ src }}
    WHERE final_event_utc > TIMESTAMP '{{ w["start"] }}' AND final_event_utc <= TIMESTAMP '{{ w["end"] }}'
),

trip_train AS (
    SELECT hk_trip, min_by(hk_train, load_dts) AS hk_train
    FROM {{ ref('link_trip_train') }}
    WHERE load_dts > {{ ctx_from }}
    GROUP BY hk_trip
),

trip_label AS (
    SELECT
        hk_trip,
        max_by(origin_eva_number, knowledge_ts) AS origin_eva_number,
        max_by(destination_eva_number, knowledge_ts) AS destination_eva_number
    FROM {{ ref('sat_trip_label') }}
    WHERE knowledge_ts > {{ ctx_from }}
    GROUP BY hk_trip
),

reasons AS (
    SELECT
        sm.hk_trip_stop,
        max_by(sm.hk_message, sm.load_dts) AS hk_delay_reason,
        count(*) AS delay_reason_count
    FROM {{ ref('link_stop_message') }} AS sm
    INNER JOIN {{ ref('hub_message') }} AS m
        ON m.hk_message = sm.hk_message
    WHERE sm.load_dts > {{ ctx_from }}
        AND m.message_kind = 'cause_code'
    GROUP BY sm.hk_trip_stop
),

weather AS (
    SELECT hk_station, hour_utc, temperature_2m, precipitation_mm, snowfall_cm, wind_gusts_kmh
    FROM {{ ref('sat_station_weather') }}
    WHERE hour_utc > TIMESTAMP '{{ w["start"] }}' - INTERVAL '1' HOUR
        AND hour_utc <= TIMESTAMP '{{ w["end"] }}'
),

-- highest DWD warning level valid at the station at any time in the event's UTC hour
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
        e.*,
        l.hk_trip,
        l.hk_station,
        coalesce(tt.hk_train, {{ unknown }}) AS hk_train,
        lb.origin_eva_number,
        lb.destination_eva_number,
        r.hk_delay_reason,
        coalesce(r.delay_reason_count, 0) AS delay_reason_count,
        wx.temperature_2m,
        wx.precipitation_mm,
        wx.snowfall_cm,
        wx.wind_gusts_kmh,
        wx.hk_station IS NOT NULL AS is_weather_known,
        coalesce(wn.warning_level, 0) AS warning_level,
        {{ to_local('coalesce(e.time_schedule_utc, e.final_event_utc)') }} AS planned_local
    FROM events AS e
    INNER JOIN {{ ref('link_trip_stop') }} AS l
        ON l.hk_trip_stop = e.hk_trip_stop
    LEFT JOIN trip_train AS tt ON tt.hk_trip = l.hk_trip
    LEFT JOIN trip_label AS lb ON lb.hk_trip = l.hk_trip
    LEFT JOIN reasons AS r ON r.hk_trip_stop = e.hk_trip_stop
    LEFT JOIN weather AS wx
        ON wx.hk_station = l.hk_station AND wx.hour_utc = date_trunc('hour', e.final_event_utc)
    LEFT JOIN warning AS wn
        ON wn.hk_station = l.hk_station AND wn.hour_utc = date_trunc('hour', e.final_event_utc)
    WHERE l.load_dts > {{ ctx_from }}
),

keyed AS (
    SELECT
        j.*,
        st.station_sk,
        st.eva_number,
        so.station_sk AS origin_station_sk,
        sd.station_sk AS destination_station_sk,
        row_number() OVER (PARTITION BY j.hk_trip_stop ORDER BY ds.event_id) AS disruption_rank,
        ds.disruption_event_key
    FROM joined AS j
    LEFT JOIN {{ ref('dim_station') }} AS st
        ON st.hk_station = j.hk_station
        AND j.final_event_utc >= st.valid_from AND j.final_event_utc < st.valid_to
    LEFT JOIN {{ ref('dim_station') }} AS so
        ON so.hk_station = {{ hash_key(['j.origin_eva_number']) }}
        AND j.final_event_utc >= so.valid_from AND j.final_event_utc < so.valid_to
    LEFT JOIN {{ ref('dim_station') }} AS sd
        ON sd.hk_station = {{ hash_key(['j.destination_eva_number']) }}
        AND j.final_event_utc >= sd.valid_from AND j.final_event_utc < sd.valid_to
    LEFT JOIN disruption_station AS ds
        ON ds.eva_number = st.eva_number
        AND CAST(j.planned_local AS date) BETWEEN ds.start_date AND ds.end_date
)

SELECT
    k.hk_trip_stop,
    k.hk_trip,
    k.event_type,
    coalesce(k.station_sk, {{ unknown }}) AS station_sk,
    coalesce(k.origin_station_sk, {{ unknown }}) AS origin_station_sk,
    coalesce(k.destination_station_sk, {{ unknown }}) AS destination_station_sk,
    k.hk_train,
    coalesce(t.hk_line, {{ unknown }}) AS hk_line,
    coalesce(t.hk_operator, {{ unknown }}) AS hk_operator,
    {{ date_key('k.planned_local') }} AS date_key,
    {{ time_key('k.planned_local') }} AS time_key,
    {{ stop_status_key('k.event_type', 'k.final_time_type', 'k.is_cancelled', 'k.is_additional', 'k.is_platform_changed') }}
        AS stop_status_key,
    coalesce(k.hk_delay_reason, {{ unknown }}) AS hk_delay_reason,
    {{ weather_band_key(
        temperature_band('k.temperature_2m'), precipitation_band('k.precipitation_mm'),
        snow_band('k.snowfall_cm'), wind_band('k.wind_gusts_kmh'), 'k.warning_level'
    ) }} AS weather_band_key,
    k.warning_level,
    coalesce(k.disruption_event_key, {{ unknown }}) AS disruption_event_key,
    k.eva_number,
    k.time_schedule_utc AS planned_utc,
    k.time_utc AS actual_utc,
    k.final_event_utc,
    k.planned_local,
    k.final_time_type,
    k.delay_min,
    k.is_on_time,
    k.is_cancelled,
    k.is_additional,
    k.is_platform_changed,
    k.version_count,
    k.first_seen_ts,
    k.last_change_ts,
    k.delay_reason_count,
    k.tier,
    k.is_weather_known,
    CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp) AS loaded_at
FROM keyed AS k
LEFT JOIN {{ ref('dim_train') }} AS t
    ON t.hk_train = k.hk_train
WHERE k.disruption_rank = 1
