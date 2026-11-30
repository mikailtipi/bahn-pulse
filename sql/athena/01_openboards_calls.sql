-- One row per OpenBoards API call: what we asked, how it went, how many events came back.
-- Times are UTC. Filter on dt (and hour) to keep scans small, e.g. WHERE dt = '2026-11-30'.
CREATE OR REPLACE VIEW openboards_calls AS
SELECT
    dt,
    hour,
    json_extract_scalar(line, '$.run_id') AS run_id,
    CAST(json_extract_scalar(line, '$.tier') AS integer) AS tier,
    json_extract_scalar(line, '$.board') AS board,
    CAST(from_iso8601_timestamp(json_extract_scalar(line, '$.polled_at')) AT TIME ZONE 'UTC' AS timestamp)
        AS polled_at_utc,
    CAST(json_extract(line, '$.eva_numbers') AS array(varchar)) AS eva_numbers,
    CAST(json_extract_scalar(line, '$.http_status') AS integer) AS http_status,
    CAST(json_extract_scalar(line, '$.attempts') AS integer) AS attempts,
    CAST(json_extract_scalar(line, '$.duration_ms') AS integer) AS duration_ms,
    CAST(json_extract(line, '$.truncated_transport_types') AS array(varchar)) AS truncated_transport_types,
    json_extract_scalar(line, '$.error') AS error,
    coalesce(
        json_array_length(json_extract(line, '$.response.departures')),
        json_array_length(json_extract(line, '$.response.arrivals')),
        0
    ) AS event_count
FROM openboards_boards_raw
