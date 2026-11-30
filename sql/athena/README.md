# Athena views over bronze

Open the Athena query editor in `eu-central-1` and pick workgroup **bahn-pulse** and database
**bahn_pulse_bronze**. The workgroup stops any query that would scan more than 10 GB.

| View | One row per | Notes |
|---|---|---|
| `openboards_calls` | OpenBoards API call | status, duration, truncation, events returned |
| `openboards_events` | train event x poll | every forecast version; `polled_at_utc` = knowledge time |
| `openboards_events_latest` | train event (per `dt`) | latest version: actual if `time_type = 'REAL'` |
| `weather_hourly` | grid cell x hour | Open-Meteo, 0.05 degree cells |
| `stations` | EVA number | latest StaDa snapshot |
| `holidays` | holiday x state | school + public, latest snapshot |

Raw tables (`*_raw`) hold one bronze JSON document per row in the column `line`.
**Always filter on `dt`** (and `hour` where it exists): one day of OpenBoards is ~1.1 GB (~$0.005).
All times are UTC. Apply view changes with `uv run python -m bahn_pulse.athena.apply_views`.

## Example queries

Most delayed trains at Frankfurt Hbf, 17:00-18:00 UTC:

```sql
SELECT e.time_schedule_utc, e.category || ' ' || e.journey_number AS train, e.line_name,
       e.event_type, round(e.delay_min, 1) AS delay_min, e.time_type, e.cancelled, e.platform
FROM openboards_events_latest e
JOIN stations s ON s.eva_number = e.eva_number
WHERE e.dt = '2026-11-30'
  AND s.name = 'Frankfurt (Main) Hbf'
  AND e.time_schedule_utc BETWEEN timestamp '2026-11-30 17:00' AND timestamp '2026-11-30 18:00'
ORDER BY e.delay_min DESC
LIMIT 20;
```

How DB's forecast for one train changed poll by poll (the bitemporal idea in one query):

```sql
SELECT polled_at_utc, time_type, time_utc, round(delay_min, 1) AS delay_min
FROM openboards_events
WHERE dt = '2026-11-30' AND category = 'ICE' AND journey_number = '127'
  AND event_type = 'arr' AND eva_number = '8000105'
ORDER BY polled_at_utc;
```

Punctuality (DB definition: less than 6 minutes late) per train category for one day:

```sql
SELECT category, count(*) AS stops,
       round(100.0 * count_if(delay_min < 6) / count(*), 1) AS punctual_pct
FROM openboards_events_latest
WHERE dt = '2026-11-29' AND time_type = 'REAL' AND NOT cancelled
GROUP BY category
HAVING count(*) > 500
ORDER BY stops DESC;
```

Health of the poller per tier:

```sql
SELECT tier, count(*) AS calls, count_if(error IS NOT NULL) AS errors,
       count_if(cardinality(truncated_transport_types) > 0) AS truncated,
       approx_percentile(duration_ms, 0.5) AS p50_ms
FROM openboards_calls
WHERE dt = '2026-11-29'
GROUP BY tier ORDER BY tier;
```

Coldest station areas yesterday:

```sql
SELECT cell_id, min(temperature_2m) AS min_temp, sum(snowfall_cm) AS snow_cm
FROM weather_hourly
WHERE dt = '2026-11-29'
GROUP BY cell_id
ORDER BY min_temp
LIMIT 10;
```
