-- The last known version of each train event (latest poll wins): actual time if DB already
-- reported it (time_type = REAL), otherwise the latest forecast.
-- "Latest" is per bronze day (dt): dt is in the window partition so that a dt filter is pushed
-- down to S3 (without it, every query reads all days). An event polled on both sides of
-- midnight UTC therefore appears once per day. Always filter on dt.
CREATE OR REPLACE VIEW openboards_events_latest AS
SELECT *
FROM (
    SELECT
        e.*,
        row_number() OVER (
            PARTITION BY e.dt, e.event_type, e.event_id, e.journey_id
            ORDER BY e.polled_at_utc DESC
        ) AS version_rank
    FROM openboards_events AS e
)
WHERE version_rank = 1
