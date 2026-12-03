---
title: Stations
---

```sql stations
select
    station_name,
    city,
    federal_state_code as state,
    tier,
    lat,
    lon,
    arrivals,
    on_time_arrivals / arrivals as punctuality,
    delay_min_sum / arrivals as avg_delay_min,
    cancelled_arrivals / planned_arrivals as cancellation_rate
from gold.gold_station_summary
where arrivals >= 100 and lat is not null
```

Arrival punctuality per station (stations with at least 100 arrivals in the period).

<PointMap data={stations} lat=lat long=lon value=punctuality valueFmt=pct0 pointName=station_name colorPalette={['#b2182b', '#f4a582', '#92c5de', '#2166ac']} height=600 basemap={'https://tile.openstreetmap.org/{z}/{x}/{y}.png'} attribution='&copy; OpenStreetMap contributors' />

## Biggest stations

```sql big
select * from ${stations} where tier = 1 order by punctuality
```

<DataTable data={big} search=true rows=20>
    <Column id=station_name title="Station" />
    <Column id=state />
    <Column id=arrivals fmt=num0 />
    <Column id=punctuality title="On time" fmt=pct1 contentType=colorscale scaleColor=blue />
    <Column id=avg_delay_min title="Avg. delay (min)" fmt=num1 />
    <Column id=cancellation_rate title="Cancelled" fmt=pct1 />
</DataTable>

## All stations

<DataTable data={stations} search=true rows=20>
    <Column id=station_name title="Station" />
    <Column id=city />
    <Column id=state />
    <Column id=tier />
    <Column id=arrivals fmt=num0 />
    <Column id=punctuality title="On time" fmt=pct1 />
    <Column id=avg_delay_min title="Avg. delay (min)" fmt=num1 />
    <Column id=cancellation_rate title="Cancelled" fmt=pct1 />
</DataTable>

<style>
  :global(.__evidence-leaflet-tile-layer__) {
    filter: grayscale(1) opacity(0.55);
  }
</style>
