{#
  Rail map layer: one row per pair of neighbouring stations (StaDa station numbers, both
  directions together) over the whole period. A segment is one hop of a trip in the bridge:
  departure from stop n-1, arrival at stop n. Delay gained = arrival delay at n minus
  departure delay at n-1 (negative = the train made up time).

  Only hops where both ends have DB's actual time (REAL) and are not cancelled. Hops longer
  than 50 km (straight line) are left out: those are long-distance trains skipping stations,
  and a straight line between their stops would cut across the map. The dashboard draws each
  segment as a straight line between the two stations, not the real track geometry.
  Segments with fewer than 30 trains are left out (keeps the exported CSV small).
#}
WITH stations AS (
    SELECT
        hk_station,
        station_number,
        name,
        lat,
        lon,
        row_number() OVER (PARTITION BY station_number ORDER BY is_main DESC, eva_number) AS rn
    FROM {{ ref('dim_station') }}
    WHERE is_current AND has_stada AND lat IS NOT NULL
),

station_of_eva AS (
    SELECT hk_station, station_number FROM stations
),

main_station AS (
    SELECT station_number, name, lat, lon FROM stations WHERE rn = 1
),

hops AS (
    SELECT
        fs.station_number AS from_station,
        ts.station_number AS to_station,
        arr.delay_min - dep.delay_min AS gained_min,
        arr.delay_min AS arr_delay_min,
        arr.is_on_time AS arr_on_time
    FROM {{ ref('bridge_trip_path') }} AS b
    INNER JOIN {{ ref('bsat_stop_delay') }} AS dep ON dep.hk_trip_stop = b.prev_hk_trip_stop_dep
    INNER JOIN {{ ref('bsat_stop_delay') }} AS arr ON arr.hk_trip_stop = b.hk_trip_stop_arr
    INNER JOIN station_of_eva AS fs ON fs.hk_station = b.prev_hk_station
    INNER JOIN station_of_eva AS ts ON ts.hk_station = b.hk_station
    WHERE dep.final_time_type = 'REAL' AND arr.final_time_type = 'REAL'
        AND NOT dep.is_cancelled AND NOT arr.is_cancelled
        AND fs.station_number <> ts.station_number
),

segments AS (
    SELECT
        least(from_station, to_station) AS station_a,
        greatest(from_station, to_station) AS station_b,
        count(*) AS trains,
        sum(gained_min) AS gained_min_sum,
        sum(arr_delay_min) AS arr_delay_min_sum,
        count_if(arr_on_time) AS on_time_arrivals,
        count_if(gained_min >= 2) AS lost_2_min
    FROM hops
    GROUP BY 1, 2
    HAVING count(*) >= 30
)

SELECT
    CAST(s.station_a AS varchar) || '-' || CAST(s.station_b AS varchar) AS segment_id,
    s.station_a,
    a.name AS station_a_name,
    a.lat AS lat_a,
    a.lon AS lon_a,
    s.station_b,
    b.name AS station_b_name,
    b.lat AS lat_b,
    b.lon AS lon_b,
    round(great_circle_distance(a.lat, a.lon, b.lat, b.lon), 1) AS distance_km,
    s.trains,
    round(s.gained_min_sum, 1) AS gained_min_sum,
    round(s.arr_delay_min_sum, 1) AS arr_delay_min_sum,
    s.on_time_arrivals,
    s.lost_2_min
FROM segments AS s
INNER JOIN main_station AS a ON a.station_number = s.station_a
INNER JOIN main_station AS b ON b.station_number = s.station_b
WHERE great_circle_distance(a.lat, a.lon, b.lat, b.lon) <= 50
