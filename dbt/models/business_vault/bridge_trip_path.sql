{#
  Bridge: the stop chain of every trip, in planned order. One row per trip x station visit,
  with the arrival and departure stop events of that visit and the keys of the stops before
  and after it. Delay propagation becomes a join over neighbours instead of a window over
  the whole link:

      bridge b
      JOIN bsat_stop_delay dep ON dep.hk_trip_stop = b.prev_hk_trip_stop_dep  -- left stop n-1
      JOIN bsat_stop_delay arr ON arr.hk_trip_stop = b.hk_trip_stop_arr       -- arrived at stop n

  A visit is (trip, station, visit number from event_id <eva>_<A|D>_<visit>); a trip that
  calls at a station twice (loops) has two visits. Rail replacement buses have opaque event
  ids, so their arrival and departure at one station are paired as visit 1.
  Order: planned arrival, else planned departure (first stop has no arrival).

  Only what OpenBoards shows: German stations; a stop missing from every poll (e.g. a big
  hub whose board was truncated) is missing here, and its neighbours are joined directly.

  Built per journey date (the date in journeyId, local start date of the trip) once every
  stop of those trips is final: a trip is complete when final events reach two days past its
  date. Whole trips are inserted at once; NOT EXISTS skips trips already in the table.
#}
{%- set src = ref('bsat_stop_delay') %}
{{ config(
    materialized='incremental',
    incremental_strategy='append',
    partitioned_by=['journey_date'],
    post_hook="{{ dv_log_window(ref('bsat_stop_delay'), 'final_event_utc', 24) }}"
) }}
{%- set w = dv_load_window(src, 'final_event_utc', 24) %}
{#- journey dates (date_from, date_to]: trips whose stops all ended before the window end #}
{%- set date_from = "date(TIMESTAMP '" ~ w['start'] ~ "') - INTERVAL '2' DAY" %}
{%- set date_to = "date(TIMESTAMP '" ~ w['end'] ~ "') - INTERVAL '2' DAY" %}

WITH trips AS (
    SELECT
        hk_trip,
        CAST(date_parse(substr(journey_id, 1, 8), '%Y%m%d') AS date) AS journey_date
    FROM {{ ref('hub_trip') }}
    WHERE load_dts > CAST({{ date_from }} AS timestamp) - INTERVAL '2' DAY
        AND regexp_like(journey_id, '^[0-9]{8}-')
),

events AS (
    SELECT
        l.hk_trip,
        t.journey_date,
        l.hk_station,
        coalesce(regexp_extract(l.event_id, '^[0-9]+_[AD]_([0-9]+)$', 1), '1') AS visit,
        d.hk_trip_stop,
        d.event_type,
        d.time_schedule_utc
    FROM {{ ref('bsat_stop_delay') }} AS d
    INNER JOIN {{ ref('link_trip_stop') }} AS l
        ON l.hk_trip_stop = d.hk_trip_stop
    INNER JOIN trips AS t
        ON t.hk_trip = l.hk_trip
    WHERE {% if w['empty'] %}false{% else %}d.final_event_utc > CAST({{ date_from }} AS timestamp)
        AND d.final_event_utc <= CAST({{ date_to }} AS timestamp) + INTERVAL '3' DAY
        AND l.load_dts > CAST({{ date_from }} AS timestamp) - INTERVAL '2' DAY
        AND t.journey_date > {{ date_from }}
        AND t.journey_date <= {{ date_to }}{% endif %}
),

visits AS (
    SELECT
        hk_trip,
        journey_date,
        hk_station,
        visit,
        max(CASE WHEN event_type = 'arr' THEN hk_trip_stop END) AS hk_trip_stop_arr,
        max(CASE WHEN event_type = 'dep' THEN hk_trip_stop END) AS hk_trip_stop_dep,
        min(CASE WHEN event_type = 'arr' THEN time_schedule_utc END) AS planned_arr_utc,
        min(CASE WHEN event_type = 'dep' THEN time_schedule_utc END) AS planned_dep_utc
    FROM events
    GROUP BY hk_trip, journey_date, hk_station, visit
),

path AS (
    SELECT
        *,
        row_number() OVER w_trip AS stop_seq,
        count(*) OVER (PARTITION BY hk_trip) AS stop_count,
        lag(hk_station) OVER w_trip AS prev_hk_station,
        lag(hk_trip_stop_dep) OVER w_trip AS prev_hk_trip_stop_dep,
        lead(hk_station) OVER w_trip AS next_hk_station,
        lead(hk_trip_stop_arr) OVER w_trip AS next_hk_trip_stop_arr
    FROM visits
    WINDOW w_trip AS (
        PARTITION BY hk_trip
        ORDER BY coalesce(planned_arr_utc, planned_dep_utc), planned_dep_utc, hk_station, visit
    )
)

SELECT
    hk_trip,
    journey_date,
    stop_seq,
    stop_count,
    hk_station,
    CAST(visit AS integer) AS visit,
    hk_trip_stop_arr,
    hk_trip_stop_dep,
    planned_arr_utc,
    planned_dep_utc,
    prev_hk_station,
    prev_hk_trip_stop_dep,
    next_hk_station,
    next_hk_trip_stop_arr,
    CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp) AS load_dts,
    'bv:bridge_trip_path' AS record_source
FROM path AS p
{%- if is_incremental() %}
WHERE NOT EXISTS (
    SELECT 1 FROM {{ this }} AS t
    WHERE t.hk_trip = p.hk_trip
        AND t.journey_date > {{ date_from }} - INTERVAL '1' DAY
)
{%- endif %}
