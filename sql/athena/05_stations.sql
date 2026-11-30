-- StaDa stations from the latest snapshot: one row per EVA number (a station can have several;
-- is_main marks the one OpenBoards events use most). Join to openboards_events on eva_number.
CREATE OR REPLACE VIEW stations AS
WITH latest AS (
    SELECT line
    FROM stada_stations_raw
    WHERE "$path" = (SELECT max("$path") FROM stada_stations_raw)
),
stations AS (
    SELECT s
    FROM latest
    CROSS JOIN UNNEST(CAST(json_extract(line, '$.result') AS array(json))) AS t (s)
)
SELECT
    json_extract_scalar(s, '$.number') AS station_number,
    json_extract_scalar(ev, '$.number') AS eva_number,
    coalesce(CAST(json_extract_scalar(ev, '$.isMain') AS boolean), false) AS is_main,
    json_extract_scalar(s, '$.name') AS name,
    json_extract_scalar(s, '$.mailingAddress.city') AS city,
    json_extract_scalar(s, '$.federalState') AS federal_state,
    json_extract_scalar(s, '$.federalStateCode') AS federal_state_code,
    json_extract_scalar(s, '$.ifopt') AS ifopt,
    json_extract_scalar(s, '$.productLine.segment') AS segment,
    CAST(json_extract_scalar(s, '$.category') AS integer) AS category,
    CAST(json_extract_scalar(ev, '$.geographicCoordinates.coordinates[0]') AS double) AS lon,
    CAST(json_extract_scalar(ev, '$.geographicCoordinates.coordinates[1]') AS double) AS lat
FROM stations
CROSS JOIN UNNEST(CAST(json_extract(s, '$.evaNumbers') AS array(json))) AS e (ev)
