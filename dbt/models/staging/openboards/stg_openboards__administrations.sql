{#
  Operators as OpenBoards describes them in each response's `administrations` list
  (administrationId -> operator code and name, transport company). One row per operator,
  description and bronze hour: the same operator appears in thousands of calls an hour.
  Source of sat_operator.
#}
{{ config(
    materialized='incremental',
    incremental_strategy='append',
    on_schema_change='append_new_columns',
    partitioned_by=['bronze_dt'],
    post_hook="DELETE FROM {{ this }} WHERE bronze_dt < CAST(current_date - INTERVAL '{{ var('staging_retention_days') }}' DAY AS varchar)"
) }}

{%- set batch = bronze_hour_batch() %}

WITH calls AS (
    SELECT
        dt AS bronze_dt,
        hour AS bronze_hour,
        CAST("$file_modified_time" AT TIME ZONE 'UTC' AS timestamp) AS load_dts,
        CAST(from_iso8601_timestamp(json_extract_scalar(line, '$.polled_at')) AT TIME ZONE 'UTC' AS timestamp)
            AS polled_at_utc,
        'openboards/v1/' || json_extract_scalar(line, '$.board') AS record_source,
        json_extract(line, '$.response.administrations') AS administrations
    FROM {{ source('bronze', 'openboards_boards_raw') }}
    WHERE {{ bronze_hour_filter(batch) }}
        AND json_extract_scalar(line, '$.http_status') = '200'
),

parsed AS (
    SELECT
        c.bronze_dt,
        c.bronze_hour,
        c.load_dts,
        c.polled_at_utc,
        c.record_source,
        json_extract_scalar(a, '$.administrationId') AS administration_id,
        json_extract_scalar(a, '$.operatorCode') AS operator_code,
        json_extract_scalar(a, '$.operatorName') AS operator_name,
        json_extract_scalar(
            element_at(CAST(coalesce(json_extract(a, '$.transportCompanies'), json_parse('[]')) AS array(json)), 1),
            '$.name'
        ) AS company_name
    FROM calls AS c
    CROSS JOIN UNNEST(CAST(coalesce(c.administrations, json_parse('[]')) AS array(json))) AS t (a)
)

SELECT
    {{ hash_key(['administration_id']) }} AS hk_operator,
    {{ hashdiff(['operator_code', 'operator_name', 'company_name']) }} AS hashdiff,
    bronze_dt,
    bronze_hour,
    min(load_dts) AS load_dts,
    min(polled_at_utc) AS polled_at_utc,
    min(record_source) AS record_source,
    administration_id,
    operator_code,
    operator_name,
    company_name
FROM parsed
WHERE administration_id IS NOT NULL
GROUP BY bronze_dt, bronze_hour, administration_id, operator_code, operator_name, company_name
