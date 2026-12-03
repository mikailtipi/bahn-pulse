{#
  One row per elevator/escalator per FaSta poll (every 15 min, ~3,800 facilities). Source of
  hub_facility, link_station_facility, sat_facility (what it is) and sat_facility_status
  (whether it works). The poll time is the knowledge time: FaSta has no change timestamp.

  FaSta gives the StaDa station number; the vault keys stations by EVA number, so the
  facility is linked to the station's main EVA (stg_stada__stations.is_main). No match =
  the unknown station key (hash of NULL).
#}
{{ config(
    materialized='incremental',
    incremental_strategy='append',
    on_schema_change='append_new_columns',
    partitioned_by=['day(polled_at_utc)'],
    post_hook="DELETE FROM {{ this }} WHERE polled_at_utc < CAST(current_date - INTERVAL '{{ var('staging_retention_days') }}' DAY AS timestamp)"
) }}

{%- set batch = bronze_hour_batch('fasta_start') %}

WITH polls AS (
    SELECT
        dt AS bronze_dt,
        hour AS bronze_hour,
        CAST("$file_modified_time" AT TIME ZONE 'UTC' AS timestamp) AS load_dts,
        CAST(from_iso8601_timestamp(json_extract_scalar(line, '$.polled_at')) AT TIME ZONE 'UTC' AS timestamp)
            AS polled_at_utc,
        json_extract(line, '$.response') AS response
    FROM {{ source('bronze', 'fasta_facilities_raw') }}
    WHERE {{ bronze_hour_filter(batch) }}
        AND json_extract_scalar(line, '$.http_status') = '200'
),

facilities AS (
    SELECT
        p.bronze_dt,
        p.bronze_hour,
        p.load_dts,
        p.polled_at_utc,
        'fasta/v2/facilities' AS record_source,
        json_extract_scalar(f, '$.equipmentnumber') AS equipment_number,
        json_extract_scalar(f, '$.type') AS facility_type,
        json_extract_scalar(f, '$.description') AS description,
        json_extract_scalar(f, '$.stationnumber') AS station_number,
        json_extract_scalar(f, '$.operatorname') AS operator_name,
        CAST(json_extract_scalar(f, '$.geocoordX') AS double) AS lon,
        CAST(json_extract_scalar(f, '$.geocoordY') AS double) AS lat,
        json_extract_scalar(f, '$.state') AS state,
        json_extract_scalar(f, '$.stateExplanation') AS state_explanation,
        json_extract_scalar(f, '$.operationalResumeDate') AS operational_resume_date
    FROM polls AS p
    CROSS JOIN UNNEST(CAST(p.response AS array(json))) AS t (f)
),

main_eva AS (
    SELECT station_number, eva_number
    FROM {{ ref('stg_stada__stations') }}
    WHERE is_main
)

SELECT
    {{ hash_key(['f.equipment_number']) }} AS hk_facility,
    {{ hash_key(['m.eva_number']) }} AS hk_station,
    {{ hash_key(['m.eva_number', 'f.equipment_number']) }} AS hk_station_facility,
    {{ hashdiff(['f.facility_type', 'f.description', 'f.station_number', 'f.operator_name',
                 'CAST(f.lon AS varchar)', 'CAST(f.lat AS varchar)']) }} AS hashdiff_facility,
    {{ hashdiff(['f.state', 'f.state_explanation', 'f.operational_resume_date']) }} AS hashdiff_status,
    f.*,
    m.eva_number
FROM facilities AS f
LEFT JOIN main_eva AS m ON m.station_number = f.station_number
