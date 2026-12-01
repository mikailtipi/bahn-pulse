{#
  One row per stop event (arrival or departure of a trip at a station) per poll, with the
  hash keys and hashdiffs the Raw Vault needs. Every poll is kept: each row is one observed
  version of DB's forecast, known at polled_at_utc (knowledge time). The Raw Vault keeps only
  the versions that changed (sat_trip_stop_change).

  Keys (verified on 2026-11-30: 981k stop events, no collisions):
  - a stop event is (journey_id, event_id); event_id is <eva>_<A|D>_<visit>, or an opaque id
    for rail replacement buses. visit > 1 means the trip calls at the station again (loops);
  - hk_trip_stop = trip x station with event_id as dependent child key.

  Incremental, one bronze hour batch per run (macros/bronze_batch.sql). Rows older than
  var('staging_retention_days') are deleted: bronze stays the full history.
#}
{{ config(
    materialized='incremental',
    incremental_strategy='append',
    on_schema_change='append_new_columns',
    partitioned_by=['day(polled_at_utc)'],
    table_properties={'vacuum_max_snapshot_age_seconds': '172800'},
    post_hook="DELETE FROM {{ this }} WHERE polled_at_utc < CAST(current_date - INTERVAL '{{ var('staging_retention_days') }}' DAY AS timestamp)"
) }}

{%- set batch = bronze_hour_batch() %}

WITH calls AS (
    SELECT
        dt AS bronze_dt,
        hour AS bronze_hour,
        CAST("$file_modified_time" AT TIME ZONE 'UTC' AS timestamp) AS load_dts,
        json_extract_scalar(line, '$.board') AS board,
        json_extract_scalar(line, '$.run_id') AS run_id,
        CAST(json_extract_scalar(line, '$.tier') AS integer) AS tier,
        array_join(CAST(json_extract(line, '$.eva_numbers') AS array(varchar)), ',') AS requested_evas,
        CAST(from_iso8601_timestamp(json_extract_scalar(line, '$.polled_at')) AT TIME ZONE 'UTC' AS timestamp)
            AS polled_at_utc,
        CAST(
            coalesce(
                json_extract(line, '$.response.departures'),
                json_extract(line, '$.response.arrivals')
            ) AS array(json)
        ) AS events
    FROM {{ source('bronze', 'openboards_boards_raw') }}
    WHERE {{ bronze_hour_filter(batch) }}
        AND json_extract_scalar(line, '$.http_status') = '200'
),

parsed AS (
    SELECT
        c.bronze_dt,
        c.bronze_hour,
        c.load_dts,
        'openboards/v1/' || c.board AS record_source,
        {{ hash_key(['c.run_id', 'c.board', 'c.requested_evas']) }} AS call_id,
        c.run_id,
        c.tier,
        c.polled_at_utc,
        CASE c.board WHEN 'departures' THEN 'dep' ELSE 'arr' END AS event_type,
        coalesce(json_extract_scalar(e, '$.departureId'), json_extract_scalar(e, '$.arrivalId')) AS event_id,
        json_extract_scalar(e, '$.journeyId') AS journey_id,
        json_extract_scalar(e, '$.evaNumber') AS eva_number,
        json_extract_scalar(e, '$.transport.category') AS category,
        json_extract_scalar(e, '$.transport.journeyNumber') AS journey_number,
        json_extract_scalar(e, '$.transport.journeyDescription') AS journey_description,
        json_extract_scalar(e, '$.transport.line.name') AS line_name,
        json_extract_scalar(e, '$.transport.type') AS transport_type,
        json_extract_scalar(e, '$.transport.administrationId') AS administration_id,
        json_extract_scalar(e, '$.journeyInfo.type') AS journey_type,
        json_extract_scalar(e, '$.journeyInfo.origin.evaNumber') AS origin_eva_number,
        json_extract_scalar(e, '$.journeyInfo.destination.evaNumber') AS destination_eva_number,
        CAST(from_iso8601_timestamp(json_extract_scalar(e, '$.journeyInfo.scheduledStartTime'))
            AT TIME ZONE 'UTC' AS timestamp) AS trip_scheduled_start_utc,
        CAST(from_iso8601_timestamp(json_extract_scalar(e, '$.timeSchedule')) AT TIME ZONE 'UTC' AS timestamp)
            AS time_schedule_utc,
        CAST(from_iso8601_timestamp(json_extract_scalar(e, '$.time')) AT TIME ZONE 'UTC' AS timestamp)
            AS time_utc,
        json_extract_scalar(e, '$.timeType') AS time_type,
        coalesce(CAST(json_extract_scalar(e, '$.cancelled') AS boolean), false) AS cancelled,
        coalesce(CAST(json_extract_scalar(e, '$.additional') AS boolean), false) AS additional,
        json_extract_scalar(e, '$.platformSchedule.name') AS platform_schedule,
        json_extract_scalar(e, '$.platformSchedule.ifopt') AS platform_schedule_ifopt,
        json_extract_scalar(e, '$.platform.name') AS platform,
        json_extract_scalar(e, '$.platform.ifopt') AS platform_ifopt,
        coalesce(CAST(json_extract(e, '$.messages') AS array(integer)), ARRAY[]) AS message_ids
    FROM calls AS c
    CROSS JOIN UNNEST(c.events) AS t (e)
)

SELECT
    -- hash keys: hubs
    {{ hash_key(['journey_id']) }} AS hk_trip,
    {{ hash_key(['eva_number']) }} AS hk_station,
    {{ hash_key(['category', 'journey_number']) }} AS hk_train,
    {{ hash_key(['line_name']) }} AS hk_line,
    {{ hash_key(['administration_id']) }} AS hk_operator,
    -- hash keys: links
    {{ hash_key(['journey_id', 'eva_number', 'event_id']) }} AS hk_trip_stop,
    {{ hash_key(['journey_id', 'category', 'journey_number']) }} AS hk_trip_train,
    {{ hash_key(['category', 'journey_number', 'line_name', 'administration_id']) }} AS hk_train_line_operator,
    -- hashdiffs: the plan (changes rarely) and the live state (changes with every forecast)
    {{ hashdiff([
        'event_type', 'time_schedule_utc', 'platform_schedule', 'platform_schedule_ifopt',
        'journey_type', 'origin_eva_number', 'destination_eva_number', 'trip_scheduled_start_utc'
    ]) }} AS hashdiff_plan,
    {{ hashdiff(['time_utc', 'time_type', 'cancelled', 'additional', 'platform', 'platform_ifopt']) }}
        AS hashdiff_change,
    *,
    date_diff('second', time_schedule_utc, time_utc) / 60.0 AS delay_min
FROM parsed
