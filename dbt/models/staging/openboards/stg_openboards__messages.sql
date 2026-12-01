{#
  One row per message per OpenBoards call. A stop event lists its messages by message_id
  (stg_openboards__stop_events.message_ids); join on (call_id, message_id).

  message_id is only valid inside one response, so it is never a business key. hk_message
  hashes what the message says: kind + code + cause + German text.
  Kinds: attribute (train features), disruption, note, cause_code (DB delay reason code),
  quality_deviation (e.g. a missing coach).
#}
{{ config(
    materialized='incremental',
    incremental_strategy='append',
    on_schema_change='append_new_columns',
    partitioned_by=['day(polled_at_utc)'],
    table_properties={'vacuum_max_snapshot_age_seconds': '172800'},
    post_hook="DELETE FROM {{ this }} WHERE polled_at_utc < CAST(current_date - INTERVAL '{{ var('staging_retention_days') }}' DAY AS timestamp)"
) }}

{%- set batch = bronze_hour_batch() %}
{%- set kinds = {
    'attributes': 'attribute',
    'disruptions': 'disruption',
    'notes': 'note',
    'risCauseCodes': 'cause_code',
    'risQualityDeviations': 'quality_deviation',
} %}

WITH calls AS (
    SELECT
        dt AS bronze_dt,
        hour AS bronze_hour,
        CAST("$file_modified_time" AT TIME ZONE 'UTC' AS timestamp) AS load_dts,
        json_extract_scalar(line, '$.board') AS board,
        json_extract_scalar(line, '$.run_id') AS run_id,
        array_join(CAST(json_extract(line, '$.eva_numbers') AS array(varchar)), ',') AS requested_evas,
        CAST(from_iso8601_timestamp(json_extract_scalar(line, '$.polled_at')) AT TIME ZONE 'UTC' AS timestamp)
            AS polled_at_utc,
        json_extract(line, '$.response.messages') AS messages
    FROM {{ source('bronze', 'openboards_boards_raw') }}
    WHERE {{ bronze_hour_filter(batch) }}
        AND json_extract_scalar(line, '$.http_status') = '200'
),

buckets AS (
    -- one scan: the messages object is a map bucket -> array of messages
    SELECT
        c.bronze_dt,
        c.bronze_hour,
        c.load_dts,
        c.polled_at_utc,
        'openboards/v1/' || c.board AS record_source,
        {{ hash_key(['c.run_id', 'c.board', 'c.requested_evas']) }} AS call_id,
        CASE b.bucket
        {%- for bucket, kind in kinds.items() %}
            WHEN '{{ bucket }}' THEN '{{ kind }}'
        {%- endfor %}
            ELSE b.bucket
        END AS message_kind,
        m
    FROM calls AS c
    CROSS JOIN UNNEST(CAST(c.messages AS map(varchar, array(json)))) AS b (bucket, items)
    CROSS JOIN UNNEST(b.items) AS t (m)
),

parsed AS (
    SELECT
        bronze_dt,
        bronze_hour,
        load_dts,
        polled_at_utc,
        record_source,
        call_id,
        message_kind,
        CAST(json_extract_scalar(m, '$.messageID') AS integer) AS message_id,
        json_extract_scalar(m, '$.code') AS code,
        json_extract_scalar(m, '$.cause') AS cause,
        CAST(json_extract_scalar(m, '$.displayPriority') AS integer) AS display_priority,
        json_extract_scalar(m, '$.disruptionID') AS disruption_id,
        element_at(
            filter(
                CAST(coalesce(json_extract(m, '$.descriptions'), json_parse('[]')) AS array(json)),
                d -> json_extract_scalar(d, '$.language') = 'deu'
            ),
            1
        ) AS description_de
    FROM buckets
)

SELECT
    {{ hash_key(['message_kind', 'code', 'cause', "json_extract_scalar(description_de, '$.text')"]) }}
        AS hk_message,
    bronze_dt,
    bronze_hour,
    load_dts,
    polled_at_utc,
    record_source,
    call_id,
    message_kind,
    message_id,
    code,
    cause,
    display_priority,
    disruption_id,
    json_extract_scalar(description_de, '$.text') AS text_de,
    json_extract_scalar(description_de, '$.textShort') AS text_short_de
FROM parsed
