{#
  Strikes and major construction works (seed ref_disruption_event), with the stations they hit
  (ref_disruption_event_station) as an array of EVA numbers. Facts attach an event when the stop
  is at one of its stations and the local event date is within start_date..end_date.
  Unknown member "none" (hash of NULL) for every stop without an event.
#}
WITH stations AS (
    SELECT
        event_id,
        array_sort(array_agg(eva_number)) AS eva_numbers,
        count_if(role = 'closed') AS closed_station_count
    FROM {{ ref('ref_disruption_event_station') }}
    GROUP BY event_id
)

SELECT
    {{ hash_key(['e.event_id']) }} AS disruption_event_key,
    e.event_id,
    e.event_type,
    e.event_name,
    e.start_date,
    e.end_date,
    date_diff('day', e.start_date, e.end_date) + 1 AS duration_days,
    e.closure_type,
    split(e.traffic_affected, ';') AS traffic_affected,
    e.event_name LIKE 'Generalsanierung%' AS is_generalsanierung,
    coalesce(s.eva_numbers, ARRAY[]) AS eva_numbers,
    coalesce(s.closed_station_count, 0) AS closed_station_count,
    e.source_url,
    e.notes
FROM {{ ref('ref_disruption_event') }} AS e
LEFT JOIN stations AS s
    ON s.event_id = e.event_id

UNION ALL

SELECT
    {{ hash_key(['CAST(NULL AS varchar)']) }}, NULL, 'none', 'No disruption event', NULL, NULL, NULL, NULL,
    ARRAY[], false, ARRAY[], 0, NULL, NULL
