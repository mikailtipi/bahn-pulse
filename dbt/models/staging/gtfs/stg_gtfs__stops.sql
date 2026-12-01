{#
  GTFS stops from every stored feed version, one row per stop and feed.

  gtfs.de stop_ids are NOT stable across versions (checked 2026-12-01): Aachen Hbf was "drt8"
  on 2026-11-21 and "68ld" on 2026-11-28, and 443 ids of the old version were reused for other
  stops. Within one weekly export, fv_free and rv_free share the ids (811 in both, identical).
  So the business key is (feed_version_date, stop_id), feed_version_date being the export day
  (bronze partition dt of both feeds). Small: rebuilt on every run.
  Stops come in two levels: stations (location_type 1) and the stops trains call at, whose
  parent_station is the station.
#}
{{ config(materialized='table') }}

WITH stops AS (
    SELECT
        feed,
        dt AS feed_version_date,
        "$path" AS file_path,
        CAST("$file_modified_time" AT TIME ZONE 'UTC' AS timestamp) AS load_dts,
        CAST(date_parse(regexp_extract("$path", '_(\d{8}T\d{6}Z)\.jsonl\.gz$', 1), '%Y%m%dT%H%i%sZ') AS timestamp)
            AS feed_version_ts,
        stop_id,
        stop_name,
        CAST(stop_lat AS double) AS lat,
        CAST(stop_lon AS double) AS lon,
        CAST(nullif(location_type, '') AS integer) AS location_type,
        nullif(parent_station, '') AS parent_station,
        nullif(platform_code, '') AS platform_code
    FROM {{ source('bronze', 'gtfs_stops') }}
)

SELECT
    {{ hash_key(['feed_version_date', 'stop_id']) }} AS hk_gtfs_stop,
    {{ hashdiff(['stop_name', 'lat', 'lon', 'location_type', 'parent_station', 'platform_code']) }} AS hashdiff,
    load_dts,
    'gtfs.de/' || feed AS record_source,
    feed,
    feed_version_date,
    feed_version_ts,
    stop_id,
    stop_name,
    lat,
    lon,
    coalesce(location_type, 0) AS location_type,
    parent_station,
    platform_code
FROM stops
