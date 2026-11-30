-- School and public holidays from the latest weekly snapshot, one row per holiday and state.
-- state_code matches stations.federal_state_code (e.g. DE-BY); nationwide holidays get 'DE'.
CREATE OR REPLACE VIEW holidays AS
WITH latest AS (
    SELECT 'school' AS kind, line
    FROM holidays_school_raw
    WHERE "$path" = (SELECT max("$path") FROM holidays_school_raw)
    UNION ALL
    SELECT 'public' AS kind, line
    FROM holidays_public_raw
    WHERE "$path" = (SELECT max("$path") FROM holidays_public_raw)
),
rows AS (
    SELECT kind, h
    FROM latest
    CROSS JOIN UNNEST(CAST(json_parse(line) AS array(json))) AS t (h)
)
SELECT
    kind,
    json_extract_scalar(h, '$.id') AS holiday_id,
    json_extract_scalar(h, '$.name[0].text') AS name,
    CAST(json_extract_scalar(h, '$.startDate') AS date) AS start_date,
    CAST(json_extract_scalar(h, '$.endDate') AS date) AS end_date,
    json_extract_scalar(h, '$.regionalScope') AS regional_scope,
    coalesce(CAST(json_extract_scalar(h, '$.nationwide') AS boolean), false) AS nationwide,
    coalesce(json_extract_scalar(sub, '$.code'), 'DE') AS state_code
FROM rows
LEFT JOIN UNNEST(CAST(coalesce(json_extract(h, '$.subdivisions'), json_parse('[]')) AS array(json)))
    AS s (sub) ON true
