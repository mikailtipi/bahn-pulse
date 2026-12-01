{#
  School and public holidays from the newest weekly snapshot, one row per holiday and region.
  state_code matches stg_stada__stations.federal_state_code (e.g. DE-BY); nationwide holidays
  get 'DE'. Local holidays carry a finer code (e.g. DE-BY-AU) in subdivision_code.
  Rebuilt on every run.
#}
{{ config(materialized='table') }}

WITH latest AS (
    {%- for kind in ['school', 'public'] %}
    SELECT
        '{{ kind }}' AS kind,
        line,
        CAST("$file_modified_time" AT TIME ZONE 'UTC' AS timestamp) AS load_dts
    FROM {{ source('bronze', 'holidays_' ~ kind ~ '_raw') }}
    WHERE "$path" = (SELECT max("$path") FROM {{ source('bronze', 'holidays_' ~ kind ~ '_raw') }})
    {%- if not loop.last %}
    UNION ALL
    {%- endif %}
    {%- endfor %}
),

holidays AS (
    SELECT
        l.kind,
        l.load_dts,
        h
    FROM latest AS l
    CROSS JOIN UNNEST(CAST(json_parse(l.line) AS array(json))) AS t (h)
),

parsed AS (
    SELECT
        h.load_dts,
        'openholidays/' || h.kind || '_holidays' AS record_source,
        h.kind,
        json_extract_scalar(h.h, '$.id') AS holiday_id,
        json_extract_scalar(h.h, '$.name[0].text') AS name,
        CAST(json_extract_scalar(h.h, '$.startDate') AS date) AS start_date,
        CAST(json_extract_scalar(h.h, '$.endDate') AS date) AS end_date,
        json_extract_scalar(h.h, '$.regionalScope') AS regional_scope,
        coalesce(CAST(json_extract_scalar(h.h, '$.nationwide') AS boolean), false) AS nationwide,
        coalesce(json_extract_scalar(sub, '$.code'), 'DE') AS subdivision_code
    FROM holidays AS h
    LEFT JOIN UNNEST(
        CAST(coalesce(json_extract(h.h, '$.subdivisions'), json_parse('[]')) AS array(json))
    ) AS s (sub) ON true
)

SELECT
    *,
    CASE
        WHEN subdivision_code = 'DE' THEN 'DE'
        ELSE array_join(slice(split(subdivision_code, '-'), 1, 2), '-')
    END AS state_code
FROM parsed
