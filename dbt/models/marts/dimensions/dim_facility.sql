{#
  Elevators and escalators, SCD type 2: one row per version, where a version starts whenever
  the description (sat_facility) or the status (sat_facility_status) changes. An outage is a
  version with state = 'INACTIVE'; its valid_from/valid_to are knowledge times (FaSta poll,
  every 15 min), so an outage started at most 15 minutes before valid_from.

  valid_from of the first version is the first poll that saw the facility (2026-12-03 for
  most), not 1900: outage durations must not reach back before we watched. Station: the
  StaDa station of the facility (dim_station, current version of its main EVA).
#}
WITH changes AS (
    SELECT
        hk_facility, knowledge_ts,
        equipment_number, facility_type, description, station_number, operator_name, lon, lat,
        CAST(NULL AS varchar) AS state, CAST(NULL AS varchar) AS state_explanation,
        CAST(NULL AS varchar) AS operational_resume_date
    FROM {{ ref('sat_facility') }}
    UNION ALL
    SELECT
        hk_facility, knowledge_ts,
        NULL, NULL, NULL, NULL, NULL, NULL, NULL,
        state, state_explanation, operational_resume_date
    FROM {{ ref('sat_facility_status') }}
),

-- both satellites change at the same poll (always on the first one): one row per timestamp
per_ts AS (
    SELECT
        hk_facility,
        knowledge_ts,
        max(equipment_number) AS equipment_number,
        max(facility_type) AS facility_type,
        max(description) AS description,
        max(station_number) AS station_number,
        max(operator_name) AS operator_name,
        max(lon) AS lon,
        max(lat) AS lat,
        max(state) AS state,
        max(state_explanation) AS state_explanation,
        max(operational_resume_date) AS operational_resume_date
    FROM changes
    GROUP BY hk_facility, knowledge_ts
),

versions AS (
    SELECT
        hk_facility,
        knowledge_ts AS valid_from,
        coalesce(
            lead(knowledge_ts) OVER w, TIMESTAMP '9999-12-31 00:00:00'
        ) AS valid_to,
        row_number() OVER w AS version_no,
        last_value(equipment_number) IGNORE NULLS OVER w_upto AS equipment_number,
        last_value(facility_type) IGNORE NULLS OVER w_upto AS facility_type,
        last_value(description) IGNORE NULLS OVER w_upto AS description,
        last_value(station_number) IGNORE NULLS OVER w_upto AS station_number,
        last_value(operator_name) IGNORE NULLS OVER w_upto AS operator_name,
        last_value(lon) IGNORE NULLS OVER w_upto AS lon,
        last_value(lat) IGNORE NULLS OVER w_upto AS lat,
        last_value(state) IGNORE NULLS OVER w_upto AS state,
        last_value(state_explanation) IGNORE NULLS OVER w_upto AS state_explanation,
        last_value(operational_resume_date) IGNORE NULLS OVER w_upto AS operational_resume_date
    FROM per_ts
    WINDOW
        w AS (PARTITION BY hk_facility ORDER BY knowledge_ts),
        w_upto AS (PARTITION BY hk_facility ORDER BY knowledge_ts ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
),

stations AS (
    SELECT station_number, name AS station_name, federal_state_code, tier,
        row_number() OVER (PARTITION BY station_number ORDER BY is_main DESC, eva_number) AS rn
    FROM {{ ref('dim_station') }}
    WHERE is_current AND has_stada
)

SELECT
    {{ hash_key(['v.hk_facility', 'CAST(v.valid_from AS varchar)']) }} AS facility_sk,
    v.hk_facility,
    v.version_no,
    v.valid_from,
    v.valid_to,
    v.valid_to = TIMESTAMP '9999-12-31 00:00:00' AS is_current,
    v.equipment_number,
    v.facility_type,
    v.description,
    v.station_number,
    s.station_name,
    s.federal_state_code,
    s.tier,
    v.operator_name,
    v.lon,
    v.lat,
    v.state,
    v.state_explanation,
    v.operational_resume_date,
    v.state = 'INACTIVE' AS is_out_of_service
FROM versions AS v
LEFT JOIN stations AS s
    ON s.station_number = v.station_number AND s.rn = 1
