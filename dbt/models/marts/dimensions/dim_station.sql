{#
  Stations, SCD type 2: one row per version of the StaDa master data (sat_station_stada; the
  StaDa Lambda takes a weekly snapshot, a changed station gets a new version).
  station_sk = hash(hk_station, valid_from) is the key facts use: a fact row picks the version
  valid at its event time. Role-playing: facts reference it as arrival, departure, origin and
  destination station (aliases in the fact queries, no copies).

  The first version is valid from 1900-01-01: data before our first snapshot uses the oldest
  known description. Stations seen on OpenBoards but missing in StaDa get one version without
  master data. Unknown member: station_sk = hash of NULL (hk_station of a NULL EVA number).
  tier = polling tier of the StaDa station (config/station_tiers.csv), i.e. how precise knowledge time is there.
#}
WITH versions AS (
    SELECT
        s.*,
        lead(s.snapshot_ts) OVER (PARTITION BY s.hk_station ORDER BY s.snapshot_ts) AS next_snapshot_ts,
        row_number() OVER (PARTITION BY s.hk_station ORDER BY s.snapshot_ts) AS version_no
    FROM {{ ref('sat_station_stada') }} AS s
),

stations AS (
    SELECT
        h.hk_station,
        h.eva_number,
        coalesce(v.version_no, 1) AS version_no,
        CASE WHEN coalesce(v.version_no, 1) = 1 THEN TIMESTAMP '1900-01-01 00:00:00' ELSE v.snapshot_ts END
            AS valid_from,
        coalesce(v.next_snapshot_ts, TIMESTAMP '9999-12-31 00:00:00') AS valid_to,
        v.next_snapshot_ts IS NULL AS is_current,
        v.hk_station IS NOT NULL AS has_stada,
        v.station_number,
        v.is_main,
        v.name,
        v.city,
        v.zipcode,
        v.federal_state,
        v.federal_state_code,
        v.ifopt,
        v.product_line,
        v.segment,
        v.category,
        v.price_category,
        v.has_parking,
        v.stepless_access,
        v.lon,
        v.lat
    FROM {{ ref('hub_station') }} AS h
    LEFT JOIN versions AS v
        ON v.hk_station = h.hk_station
)

SELECT
    {{ hash_key(['s.hk_station', 's.valid_from']) }} AS station_sk,
    s.*,
    t.tier
FROM stations AS s
LEFT JOIN {{ ref('station_tiers') }} AS t
    ON t.stada_number = CAST(s.station_number AS integer) -- all EVA numbers of a station share its tier

UNION ALL

SELECT
    {{ hash_key(['CAST(NULL AS varchar)']) }} AS station_sk,
    {{ hash_key(['CAST(NULL AS varchar)']) }} AS hk_station,
    NULL, 1, TIMESTAMP '1900-01-01 00:00:00', TIMESTAMP '9999-12-31 00:00:00', true, false,
    NULL, NULL, 'Unknown', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
    NULL, NULL, NULL
