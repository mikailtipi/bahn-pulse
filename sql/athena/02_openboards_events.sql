-- One row per train event (arrival or departure at a station) per poll.
-- The same event appears once per poll: every row is one version of DB's forecast, observed at
-- polled_at_utc (our knowledge time). time_type: SCHEDULE, PREVIEW (forecast) or REAL (actual).
-- All timestamps are UTC. Filter on dt (and hour) to keep scans small.
CREATE OR REPLACE VIEW openboards_events AS
WITH calls AS (
    SELECT
        dt,
        hour,
        json_extract_scalar(line, '$.board') AS board,
        CAST(json_extract_scalar(line, '$.tier') AS integer) AS tier,
        json_extract_scalar(line, '$.run_id') AS run_id,
        from_iso8601_timestamp(json_extract_scalar(line, '$.polled_at')) AS polled_at,
        CAST(
            coalesce(
                json_extract(line, '$.response.departures'),
                json_extract(line, '$.response.arrivals')
            ) AS array(json)
        ) AS events
    FROM openboards_boards_raw
    WHERE json_extract_scalar(line, '$.http_status') = '200'
),
events AS (
    SELECT
        c.dt,
        c.hour,
        c.board,
        c.tier,
        c.run_id,
        c.polled_at,
        e
    FROM calls AS c
    CROSS JOIN UNNEST(c.events) AS t (e)
)
SELECT
    dt,
    hour,
    CASE board WHEN 'departures' THEN 'dep' ELSE 'arr' END AS event_type,
    coalesce(
        json_extract_scalar(e, '$.departureId'), json_extract_scalar(e, '$.arrivalId')
    ) AS event_id,
    json_extract_scalar(e, '$.journeyId') AS journey_id,
    json_extract_scalar(e, '$.evaNumber') AS eva_number,
    json_extract_scalar(e, '$.transport.category') AS category,
    json_extract_scalar(e, '$.transport.journeyNumber') AS journey_number,
    json_extract_scalar(e, '$.transport.line.name') AS line_name,
    json_extract_scalar(e, '$.transport.type') AS transport_type,
    json_extract_scalar(e, '$.transport.administrationId') AS administration_id,
    CAST(from_iso8601_timestamp(json_extract_scalar(e, '$.timeSchedule')) AT TIME ZONE 'UTC' AS timestamp)
        AS time_schedule_utc,
    CAST(from_iso8601_timestamp(json_extract_scalar(e, '$.time')) AT TIME ZONE 'UTC' AS timestamp)
        AS time_utc,
    json_extract_scalar(e, '$.timeType') AS time_type,
    date_diff(
        'second',
        from_iso8601_timestamp(json_extract_scalar(e, '$.timeSchedule')),
        from_iso8601_timestamp(json_extract_scalar(e, '$.time'))
    ) / 60.0 AS delay_min,
    coalesce(CAST(json_extract_scalar(e, '$.cancelled') AS boolean), false) AS cancelled,
    coalesce(CAST(json_extract_scalar(e, '$.additional') AS boolean), false) AS additional,
    json_extract_scalar(e, '$.platformSchedule.name') AS platform_schedule,
    json_extract_scalar(e, '$.platform.name') AS platform,
    CAST(polled_at AT TIME ZONE 'UTC' AS timestamp) AS polled_at_utc,
    tier,
    run_id
FROM events
