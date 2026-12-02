{#
  Trains as passengers know them (category + number, e.g. ICE 599), with what OpenBoards last
  said about them: transport type, line, operator. Type 1 (latest value wins): these
  attributes describe the train, they are not history we analyse.

  Incremental merge on hk_train: each run reads only the newest plan versions
  (sat_trip_stop_plan, 1 day before the last run's newest), so the cost stays flat.
  segment groups transport types; db_segment follows DB's official punctuality statistics
  (Fernverkehr vs. Nahverkehr incl. S-Bahn, as in ref_db_official_punctuality), for the comparison with DB's numbers.
#}
{{ config(
    materialized='incremental',
    incremental_strategy='merge',
    unique_key='hk_train',
    merge_exclude_columns=['hk_train', 'first_seen_ts'],
    table_type='iceberg'
) }}

WITH plan AS (
    SELECT
        {{ hash_key(['category', 'journey_number']) }} AS hk_train,
        category,
        journey_number,
        transport_type,
        line_name,
        administration_id,
        knowledge_ts
    FROM {{ ref('sat_trip_stop_plan') }}
    WHERE category IS NOT NULL AND journey_number IS NOT NULL
    {%- if is_incremental() %}
        AND knowledge_ts > (SELECT max(last_seen_ts) FROM {{ this }}) - INTERVAL '1' DAY
    {%- endif %}
),

trains AS (
    SELECT
        hk_train,
        max_by(category, knowledge_ts) AS category,
        max_by(journey_number, knowledge_ts) AS journey_number,
        max_by(transport_type, knowledge_ts) AS transport_type,
        max_by(line_name, knowledge_ts) AS line_name,
        max_by(administration_id, knowledge_ts) AS administration_id,
        min(knowledge_ts) AS first_seen_ts,
        max(knowledge_ts) AS last_seen_ts
    FROM plan
    GROUP BY hk_train
)

SELECT
    hk_train,
    category,
    CAST(journey_number AS varchar) AS journey_number,
    category || ' ' || CAST(journey_number AS varchar) AS train_name,
    transport_type,
    CASE
        WHEN transport_type IN ('HIGH_SPEED_TRAIN', 'INTERCITY_TRAIN', 'INTER_REGIONAL_TRAIN') THEN 'long_distance'
        WHEN transport_type = 'REGIONAL_TRAIN' THEN 'regional'
        WHEN transport_type = 'CITY_TRAIN' THEN 's_bahn'
        ELSE 'other'
    END AS segment,
    CASE
        WHEN transport_type IN ('HIGH_SPEED_TRAIN', 'INTERCITY_TRAIN', 'INTER_REGIONAL_TRAIN') THEN 'Fernverkehr'
        WHEN transport_type IN ('REGIONAL_TRAIN', 'CITY_TRAIN') THEN 'Nahverkehr'
    END AS db_segment,
    line_name,
    {{ hash_key(['line_name']) }} AS hk_line,
    administration_id,
    {{ hash_key(['administration_id']) }} AS hk_operator,
    first_seen_ts,
    last_seen_ts
FROM trains
{%- if not is_incremental() %}

UNION ALL

SELECT
    {{ hash_key(['CAST(NULL AS varchar)']) }}, NULL, NULL, 'Unknown', NULL, 'other', NULL, NULL,
    {{ hash_key(['CAST(NULL AS varchar)']) }}, NULL, {{ hash_key(['CAST(NULL AS varchar)']) }},
    NULL, NULL
{%- endif %}
