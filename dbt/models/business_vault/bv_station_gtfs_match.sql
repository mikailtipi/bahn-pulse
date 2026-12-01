{#
  GTFS stop -> EVA station, per GTFS feed version (gtfs.de stop_ids change every week).
  A business rule, so Business Vault, not a raw same-as link: no source states the mapping.

  Rules, in order:
  1. manual    - config/station_gtfs_overrides.csv (by stop name; empty eva_number = no match)
  2. exact     - same coordinates (< 1 m): gtfs.de takes positions from DB data, so most stops
                 sit exactly on their StaDa station
  3. name      - within 300 m and the names agree: one name's tokens are all in the other's,
                 or normalized Levenshtein similarity >= 0.6 (macros/station_names.sql);
                 or within 100 m and both names share a distinctive word (4+ letters, not a
                 generic one like "hbf"): "Windeck Rosbach Bf" = "Rosbach (Sieg)"
  Everything else stays unmatched (trams, private and foreign railways have no EVA station).
  One row per GTFS stop, matched or not, so coverage can be measured.
#}
{{ config(materialized='table', table_type='iceberg') }}

WITH gtfs AS (
    SELECT
        h.hk_gtfs_stop,
        h.feed_version_date,
        h.stop_id,
        s.stop_name,
        s.lat,
        s.lon,
        s.location_type,
        {{ station_name_tokens('s.stop_name') }} AS tokens
    FROM {{ ref('hub_gtfs_stop') }} AS h
    INNER JOIN (
        SELECT *, row_number() OVER (PARTITION BY hk_gtfs_stop ORDER BY feed_version_ts DESC) AS rn
        FROM {{ ref('sat_gtfs_stop') }}
    ) AS s ON s.hk_gtfs_stop = h.hk_gtfs_stop AND s.rn = 1
),

stations AS (
    SELECT
        h.hk_station,
        h.eva_number,
        s.name,
        s.lat,
        s.lon,
        s.is_main,
        {{ station_name_tokens('s.name') }} AS tokens
    FROM {{ ref('hub_station') }} AS h
    INNER JOIN (
        SELECT *, row_number() OVER (PARTITION BY hk_station ORDER BY snapshot_ts DESC) AS rn
        FROM {{ ref('sat_station_stada') }}
    ) AS s ON s.hk_station = h.hk_station AND s.rn = 1
    WHERE s.lat IS NOT NULL
),

pairs AS (
    SELECT
        g.hk_gtfs_stop,
        st.hk_station,
        st.eva_number,
        st.is_main,
        6371000 * sqrt(
            power(radians(st.lat - g.lat), 2)
            + power(radians(st.lon - g.lon) * cos(radians(g.lat)), 2)
        ) AS distance_m,
        1.0 - levenshtein_distance(array_join(g.tokens, ''), array_join(st.tokens, ''))
            / CAST(greatest(length(array_join(g.tokens, '')), length(array_join(st.tokens, '')), 1) AS double)
            AS name_similarity,
        cardinality(g.tokens) > 0 AND cardinality(st.tokens) > 0
            AND (cardinality(array_except(g.tokens, st.tokens)) = 0
                 OR cardinality(array_except(st.tokens, g.tokens)) = 0) AS tokens_contained,
        cardinality(filter(
            array_intersect(g.tokens, st.tokens),
            t -> length(t) >= 4 AND t NOT IN ('hbf', 'nord', 'west', 'stadt', 'mitte', 'bahn', 'haltepunkt')
        )) > 0 AS shares_word
    FROM gtfs AS g
    INNER JOIN stations AS st
        ON abs(st.lat - g.lat) < 0.003 AND abs(st.lon - g.lon) < 0.005  -- ~300 m box
),

ranked AS (
    SELECT
        *,
        distance_m < 1 AS is_exact,
        (distance_m <= 300 AND (tokens_contained OR name_similarity >= 0.6))
            OR (distance_m <= 100 AND shares_word) AS is_name_match,
        row_number() OVER (
            PARTITION BY hk_gtfs_stop
            ORDER BY
                distance_m < 1 DESC,
                (tokens_contained OR name_similarity >= 0.6) DESC,
                shares_word DESC,
                name_similarity DESC,
                distance_m,
                is_main DESC
        ) AS rn
    FROM pairs
),

best AS (
    SELECT * FROM ranked WHERE rn = 1 AND (is_exact OR is_name_match)
),

overrides AS (
    SELECT o.gtfs_stop_name, nullif(trim(o.eva_number), '') AS eva_number, h.hk_station
    FROM {{ ref('station_gtfs_overrides') }} AS o
    LEFT JOIN {{ ref('hub_station') }} AS h ON h.eva_number = nullif(trim(o.eva_number), '')
)

SELECT
    {{ hash_key(['g.feed_version_date', 'g.stop_id', "coalesce(o.eva_number, CASE WHEN o.gtfs_stop_name IS NULL THEN b.eva_number END)"]) }}
        AS hk_station_gtfs_stop,
    g.hk_gtfs_stop,
    g.feed_version_date,
    g.stop_id,
    g.stop_name,
    g.location_type,
    CASE WHEN o.gtfs_stop_name IS NOT NULL THEN o.hk_station ELSE b.hk_station END AS hk_station,
    CASE WHEN o.gtfs_stop_name IS NOT NULL THEN o.eva_number ELSE b.eva_number END AS eva_number,
    CASE
        WHEN o.gtfs_stop_name IS NOT NULL AND o.eva_number IS NULL THEN 'manual_no_match'
        WHEN o.gtfs_stop_name IS NOT NULL THEN 'manual'
        WHEN b.is_exact THEN 'exact'
        WHEN b.is_name_match THEN 'name'
        ELSE 'unmatched'
    END AS match_method,
    round(b.distance_m, 1) AS distance_m,
    round(b.name_similarity, 3) AS name_similarity,
    CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp) AS load_dts,
    'bv:station_gtfs_match' AS record_source
FROM gtfs AS g
LEFT JOIN best AS b ON b.hk_gtfs_stop = g.hk_gtfs_stop
LEFT JOIN overrides AS o ON o.gtfs_stop_name = g.stop_name
