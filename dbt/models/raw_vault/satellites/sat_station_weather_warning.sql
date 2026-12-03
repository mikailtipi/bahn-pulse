{#
  Multi-active satellite on hub_station: every DWD alert whose event polygon contains the
  station (one row per station EVA number and alert). Raw: the alert as DWD sent it, no
  business rule; which alert is still valid (Update / Cancel replace older ones) is decided in
  the Business Vault (bv_station_weather_warning).

  Point in polygon on the station's StaDa coordinates. DWD may limit a warning to an altitude
  band (altitude_m / ceiling_m, e.g. snow above 400 m); station altitude is unknown, so that
  limit is kept but not applied.
  Insert-only: alerts never change, so an alert is matched once (NOT EXISTS by warning id).
#}
{{ config(partitioned_by=['month(sent_utc)']) }}

WITH alerts AS (
    SELECT *
    FROM {{ ref('stg_dwd__alerts') }} AS a
    WHERE a.status = 'Actual'
        AND cardinality(a.polygons) > 0
    {%- if is_incremental() %}
        AND NOT EXISTS (SELECT 1 FROM {{ this }} AS t WHERE t.warning_id = a.warning_id)
    {%- endif %}
),

shapes AS (
    SELECT a.warning_id, ST_GeometryFromText(p) AS shape
    FROM alerts AS a
    CROSS JOIN UNNEST(a.polygons) AS t (p)
),

stations AS (
    SELECT hk_station, ST_Point(lon, lat) AS point
    FROM {{ ref('stg_stada__stations') }}
    WHERE lon IS NOT NULL AND lat IS NOT NULL
),

matches AS (
    SELECT DISTINCT s.hk_station, sh.warning_id
    FROM shapes AS sh
    INNER JOIN stations AS s ON ST_Contains(sh.shape, s.point)
)

SELECT
    m.hk_station,
    a.hk_weather_warning,
    m.warning_id,
    a.sent_utc,
    a.msg_type,
    a.references_ids,
    a.event,
    a.event_group,
    a.severity,
    a.severity_level,
    a.onset_utc,
    a.expires_utc,
    a.altitude_m,
    a.ceiling_m,
    a.load_dts,
    a.record_source
FROM matches AS m
INNER JOIN alerts AS a ON a.warning_id = m.warning_id
