{#
  The knowledge-time axis of the star table: per stop event, versions are numbered 1..n, each
  version is valid until the next one starts (no gap, no overlap), only the last one is open
  (9999-12-31) and flagged is_latest_version, and every interval has positive length.
#}
WITH v AS (
    SELECT
        hk_trip_stop,
        version_no,
        knowledge_valid_from,
        knowledge_valid_to,
        is_latest_version,
        row_number() OVER w AS expected_no,
        lead(knowledge_valid_from) OVER w AS next_from,
        count(*) OVER (PARTITION BY hk_trip_stop) AS versions
    FROM {{ ref('fct_delay_forecast_history') }}
    WHERE final_event_utc > current_timestamp - INTERVAL '3' DAY
    WINDOW w AS (PARTITION BY hk_trip_stop ORDER BY version_no)
)

SELECT *
FROM v
WHERE version_no <> expected_no
    OR knowledge_valid_from >= knowledge_valid_to
    OR (next_from IS NOT NULL AND knowledge_valid_to <> next_from)
    OR (next_from IS NULL AND knowledge_valid_to <> TIMESTAMP '9999-12-31 00:00:00')
    OR is_latest_version <> (version_no = versions)
