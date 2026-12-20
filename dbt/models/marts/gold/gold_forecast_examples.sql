{#
  A few single stop events with every forecast version DB showed in the last 3 hours before the
  train arrived: the bitemporal fact made visible, one train at a time.
  Candidates: long-distance arrivals at tier 1 stations (2 min polls) in the last 14 days of
  data, ended with DB's actual time (REAL), not cancelled, 15 to 90 min late, first seen at least
  2 h before arrival, at least 8 versions. Two honest groups, picked by rule (not by hand):
  - 'missed': the forecast 60 min before showed under 6 min late (top 8 by the gap);
  - 'predicted': the forecast 60 min before was within 3 min of the final delay (top 4 by
    number of versions: the forecasts DB updated most often).
  Forecasts below -5 min 60 min before are left out (DB's early-time anomaly, see tests).
  Grain: example x forecast version (versions valid in [arrival - 180 min, arrival]).
#}
WITH events AS (
    SELECT
        f.hk_trip_stop,
        max(f.hk_train) AS hk_train,
        max(f.station_sk) AS station_sk,
        max(f.final_event_utc) AS final_event_utc,
        max(f.final_delay_min) AS final_delay_min,
        count(*) AS versions,
        min(f.knowledge_valid_from) AS first_seen,
        -- the version valid 60 min before the actual arrival
        max_by(
            f.forecast_delay_min,
            CASE WHEN f.knowledge_valid_from <= f.final_event_utc - INTERVAL '60' MINUTE
                THEN f.knowledge_valid_from END
        ) AS forecast_60_min
    FROM {{ ref('fct_delay_forecast_history') }} AS f
    WHERE f.tier = 1
        AND f.event_type = 'arr'
        AND f.final_time_type = 'REAL'
        AND NOT f.is_cancelled_final
        AND f.final_event_utc >= (
            SELECT max(final_event_utc) FROM {{ ref('fct_delay_forecast_history') }}
        ) - INTERVAL '14' DAY
    GROUP BY 1
),

candidates AS (
    SELECT
        e.*,
        t.train_name,
        s.name AS station_name,
        CASE
            WHEN e.forecast_60_min < 6 THEN 'missed'
            WHEN abs(e.forecast_60_min - e.final_delay_min) <= 3 THEN 'predicted'
        END AS example_group,
        -- coupled trains (e.g. two night-train numbers) share one arrival: keep one
        row_number() OVER (
            PARTITION BY e.station_sk, e.final_event_utc ORDER BY t.train_name
        ) AS same_arrival_rank
    FROM events AS e
    INNER JOIN {{ ref('dim_train') }} AS t ON t.hk_train = e.hk_train
    INNER JOIN {{ ref('dim_station') }} AS s ON s.station_sk = e.station_sk
    WHERE t.segment = 'long_distance'
        AND e.final_delay_min BETWEEN 15 AND 90
        AND e.versions >= 8
        AND e.first_seen <= e.final_event_utc - INTERVAL '120' MINUTE
        AND e.forecast_60_min >= -5
),

ranked AS (
    SELECT
        c.*,
        row_number() OVER (
            PARTITION BY c.example_group
            ORDER BY CASE c.example_group
                WHEN 'missed' THEN c.final_delay_min - c.forecast_60_min
                ELSE c.versions END DESC,
            c.hk_trip_stop
        ) AS group_rank
    FROM candidates AS c
    WHERE c.example_group IS NOT NULL AND c.same_arrival_rank = 1
),

examples AS (
    SELECT
        r.*,
        row_number() OVER (ORDER BY r.example_group, r.group_rank) AS example_id
    FROM ranked AS r
    WHERE (r.example_group = 'missed' AND r.group_rank <= 8)
        OR (r.example_group = 'predicted' AND r.group_rank <= 4)
)

SELECT
    x.example_id,
    x.example_group,
    x.train_name,
    x.station_name,
    x.train_name || ' to ' || x.station_name || ', '
        || date_format({{ to_local('x.final_event_utc') }}, '%e %b %H:%i')
        || ' (+' || CAST(CAST(round(x.final_delay_min) AS integer) AS varchar) || ' min)' AS example_label,
    {{ to_local('x.final_event_utc') }} AS actual_arrival_local,
    round(x.final_delay_min, 1) AS final_delay_min,
    round(x.forecast_60_min, 1) AS forecast_60_min,
    f.version_no,
    -- minutes before the actual arrival when this version became known (clipped to 180)
    -least(
        date_diff('second', f.knowledge_valid_from, x.final_event_utc) / 60.0, 180
    ) AS minutes_from_arrival,
    {{ to_local('f.knowledge_valid_from') }} AS known_from_local,
    f.forecast_delay_min,
    f.time_type
FROM examples AS x
INNER JOIN {{ ref('fct_delay_forecast_history') }} AS f
    ON f.hk_trip_stop = x.hk_trip_stop
    AND f.final_event_utc = x.final_event_utc
WHERE f.knowledge_valid_from <= x.final_event_utc
    AND f.knowledge_valid_to > x.final_event_utc - INTERVAL '180' MINUTE
