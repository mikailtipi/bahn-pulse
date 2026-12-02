{#
  Tier 1 stations (polled every 2 min) have trains in every daytime hour. A daytime station
  hour with no planned event at any of the station's EVA numbers means the board came back
  empty. Counted per StaDa station, not per EVA: OpenBoards reports some EVAs of a station
  never (Berlin Hbf 8011160 is always empty, its trains come under 8098160 and 8089021).
  A few hits are normal (closures); many mean the poller lost stations.
#}
{{ config(severity='warn', warn_if='>10', error_if='>200') }}

SELECT s.station_number, max(s.name) AS station_name, h.hour_local
FROM {{ ref('fct_station_hourly_health') }} AS h
INNER JOIN {{ ref('dim_station') }} AS s ON s.station_sk = h.station_sk
WHERE h.tier = 1
    AND h.hour_utc > current_timestamp - INTERVAL '2' DAY
    AND hour(h.hour_local) BETWEEN 7 AND 21
GROUP BY s.station_number, h.hour_local
HAVING sum(h.planned_event_count) = 0
