{#
  StaDa stations from the newest snapshot, one row per EVA number (the business key of
  hub_station). A station (StaDa number) can have several EVA numbers; is_main marks the main one.
  Small (5.4k stations): rebuilt on every run.
#}
{{ config(materialized='table') }}

WITH latest AS (
    SELECT
        line,
        CAST("$file_modified_time" AT TIME ZONE 'UTC' AS timestamp) AS load_dts
    FROM {{ source('bronze', 'stada_stations_raw') }}
    WHERE "$path" = (SELECT max("$path") FROM {{ source('bronze', 'stada_stations_raw') }})
),

stations AS (
    SELECT
        l.load_dts,
        s
    FROM latest AS l
    CROSS JOIN UNNEST(CAST(json_extract(l.line, '$.result') AS array(json))) AS t (s)
),

parsed AS (
    SELECT
        load_dts,
        'stada/v2/stations' AS record_source,
        json_extract_scalar(ev, '$.number') AS eva_number,
        json_extract_scalar(s, '$.number') AS station_number,
        coalesce(CAST(json_extract_scalar(ev, '$.isMain') AS boolean), false) AS is_main,
        json_extract_scalar(s, '$.name') AS name,
        json_extract_scalar(s, '$.mailingAddress.city') AS city,
        json_extract_scalar(s, '$.mailingAddress.zipcode') AS zipcode,
        json_extract_scalar(s, '$.federalState') AS federal_state,
        json_extract_scalar(s, '$.federalStateCode') AS federal_state_code,
        json_extract_scalar(s, '$.ifopt') AS ifopt,
        json_extract_scalar(s, '$.productLine.productLine') AS product_line,
        json_extract_scalar(s, '$.productLine.segment') AS segment,
        CAST(json_extract_scalar(s, '$.category') AS integer) AS category,
        CAST(json_extract_scalar(s, '$.priceCategory') AS integer) AS price_category,
        coalesce(CAST(json_extract_scalar(s, '$.hasParking') AS boolean), false) AS has_parking,
        coalesce(json_extract_scalar(s, '$.hasSteplessAccess'), 'unknown') AS stepless_access,
        CAST(json_extract_scalar(ev, '$.geographicCoordinates.coordinates[0]') AS double) AS lon,
        CAST(json_extract_scalar(ev, '$.geographicCoordinates.coordinates[1]') AS double) AS lat
    FROM stations
    CROSS JOIN UNNEST(CAST(json_extract(s, '$.evaNumbers') AS array(json))) AS e (ev)
)

SELECT
    {{ hash_key(['eva_number']) }} AS hk_station,
    {{ hashdiff([
        'station_number', 'is_main', 'name', 'city', 'zipcode', 'federal_state', 'federal_state_code',
        'ifopt', 'product_line', 'segment', 'category', 'price_category', 'has_parking',
        'stepless_access', 'lon', 'lat'
    ]) }} AS hashdiff,
    *
FROM parsed
