{#
  DWD weather warnings (CAP), one row per alert. The same alert is in several packages (each
  DIFF that carried it and every daily STATUS), so rows are deduplicated by identifier; the
  content of an identifier never changes (a change is a new alert that references the old one).
  Small (a few hundred alerts a week): rebuilt on every run.

  severity_level follows DWD's warning levels: 1 Minor (Wetterwarnung), 2 Moderate (markante
  Warnung), 3 Severe (Unwetterwarnung), 4 Extreme (extremes Unwetter). Preliminary information
  ("VORABINFORMATION ...") is not a warning and gets level 0.
#}
{{ config(materialized='table') }}

WITH lines AS (
    SELECT
        line,
        CAST("$file_modified_time" AT TIME ZONE 'UTC' AS timestamp) AS load_dts
    FROM {{ source('bronze', 'dwd_alerts_raw') }}
    WHERE dt >= '2026-11-01'
),

parsed AS (
    SELECT
        json_extract_scalar(line, '$.identifier') AS warning_id,
        json_extract_scalar(line, '$.status') AS status,
        json_extract_scalar(line, '$.msg_type') AS msg_type,
        CAST(from_iso8601_timestamp(json_extract_scalar(line, '$.sent')) AT TIME ZONE 'UTC' AS timestamp) AS sent_utc,
        CAST(json_extract(line, '$.references') AS array(varchar)) AS references_ids,
        json_extract_scalar(line, '$.event') AS event,
        json_extract_scalar(line, '$.event_group') AS event_group,
        json_extract_scalar(line, '$.event_code_ii') AS event_code_ii,
        json_extract_scalar(line, '$.severity') AS severity,
        CAST(from_iso8601_timestamp(json_extract_scalar(line, '$.onset')) AT TIME ZONE 'UTC' AS timestamp) AS onset_utc,
        CAST(from_iso8601_timestamp(json_extract_scalar(line, '$.expires')) AT TIME ZONE 'UTC' AS timestamp) AS expires_utc,
        json_extract_scalar(line, '$.headline') AS headline,
        CAST(json_extract(line, '$.polygons') AS array(varchar)) AS polygons,
        cardinality(CAST(json_extract(line, '$.warncell_ids') AS array(varchar))) AS warncell_count,
        CAST(json_extract_scalar(line, '$.altitude_m') AS double) AS altitude_m,
        CAST(json_extract_scalar(line, '$.ceiling_m') AS double) AS ceiling_m,
        load_dts
    FROM lines
),

one AS (
    SELECT *, row_number() OVER (PARTITION BY warning_id ORDER BY load_dts) AS rn
    FROM parsed
    WHERE warning_id IS NOT NULL
)

SELECT
    {{ hash_key(['warning_id']) }} AS hk_weather_warning,
    warning_id,
    status,
    msg_type,
    sent_utc,
    references_ids,
    event,
    event_group,
    event_code_ii,
    severity,
    CASE
        WHEN event LIKE 'VORABINFORMATION%' THEN 0
        WHEN severity = 'Minor' THEN 1
        WHEN severity = 'Moderate' THEN 2
        WHEN severity = 'Severe' THEN 3
        WHEN severity = 'Extreme' THEN 4
        ELSE 0
    END AS severity_level,
    onset_utc,
    expires_utc,
    headline,
    polygons,
    warncell_count,
    altitude_m,
    ceiling_m,
    load_dts,
    'dwd/cap/communeunion' AS record_source
FROM one
WHERE rn = 1
