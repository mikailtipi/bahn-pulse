---
title: Rail network
---

<script>
    const segmentsUrl = addBasePath('/segments.geojson');
</script>

Where do trains **lose time**? Every line is one hop between two neighbouring stations, coloured
by the average delay a train gains on it: arrival delay at the next station minus departure delay
at the station before. Only hops where DB reported actual times (REAL) at both ends, and only
segments with at least 30 trains in the period.

```sql segments
select
    segment_id,
    station_a_name || ' – ' || station_b_name as segment,
    trains,
    gained_min_sum / trains as gained_min,
    arr_delay_min_sum / trains as arr_delay_min,
    on_time_arrivals / trains as punctuality,
    lost_2_min / trains as lost_2_min_share,
    distance_km,
    case
        when gained_min_sum / trains < -0.5 then 'recovers'
        when gained_min_sum / trains < 0.25 then 'neutral'
        when gained_min_sum / trains < 1 then 'loses'
        else 'loses_much' end as band
from gold.gold_segment_delay
where trains >= 30
```

```sql recovers
select * from ${segments} where band = 'recovers'
```

```sql neutral
select * from ${segments} where band = 'neutral'
```

```sql loses
select * from ${segments} where band = 'loses'
```

```sql loses_much
select * from ${segments} where band = 'loses_much'
```

<span style="color:#2166ac">■</span> makes up more than 0.5 min &nbsp;
<span style="color:#a0a0a0">■</span> −0.5 to +0.25 min &nbsp;
<span style="color:#f4a582">■</span> loses 0.25 to 1 min &nbsp;
<span style="color:#b2182b">■</span> loses more than 1 min (average per train)

<BaseMap height=650 basemap={'https://tile.openstreetmap.org/{z}/{x}/{y}.png'} attribution='&copy; OpenStreetMap contributors' legend=false>
    <Areas data={neutral} geoJsonUrl={segmentsUrl} geoId=segment_id areaCol=segment_id borderColor='#a0a0a0' borderWidth=1.5 legend=false tooltip={[{id: 'segment', showColumnName: false, valueClass: 'font-bold'}, {id: 'trains', fmt: 'num0'}, {id: 'gained_min', title: 'Delay gained (min)', fmt: 'num2'}, {id: 'punctuality', title: 'On time at arrival', fmt: 'pct1'}]} />
    <Areas data={recovers} geoJsonUrl={segmentsUrl} geoId=segment_id areaCol=segment_id borderColor='#2166ac' borderWidth=2.5 legend=false tooltip={[{id: 'segment', showColumnName: false, valueClass: 'font-bold'}, {id: 'trains', fmt: 'num0'}, {id: 'gained_min', title: 'Delay gained (min)', fmt: 'num2'}, {id: 'punctuality', title: 'On time at arrival', fmt: 'pct1'}]} />
    <Areas data={loses} geoJsonUrl={segmentsUrl} geoId=segment_id areaCol=segment_id borderColor='#f4a582' borderWidth=2.5 legend=false tooltip={[{id: 'segment', showColumnName: false, valueClass: 'font-bold'}, {id: 'trains', fmt: 'num0'}, {id: 'gained_min', title: 'Delay gained (min)', fmt: 'num2'}, {id: 'punctuality', title: 'On time at arrival', fmt: 'pct1'}]} />
    <Areas data={loses_much} geoJsonUrl={segmentsUrl} geoId=segment_id areaCol=segment_id borderColor='#b2182b' borderWidth=3.5 legend=false tooltip={[{id: 'segment', showColumnName: false, valueClass: 'font-bold'}, {id: 'trains', fmt: 'num0'}, {id: 'gained_min', title: 'Delay gained (min)', fmt: 'num2'}, {id: 'punctuality', title: 'On time at arrival', fmt: 'pct1'}]} />
</BaseMap>

Lines are drawn straight between the two stations, not along the real track. Hops longer than
50 km are left out: long-distance trains skip stations, and their straight lines would cut across
the map. The regional and S-Bahn trains on the same tracks still show those corridors.

## Segments where trains lose the most time

```sql worst
select * from ${segments} where trains >= 100 order by gained_min desc limit 50
```

<DataTable data={worst} search=true rows=15>
    <Column id=segment />
    <Column id=trains fmt=num0 />
    <Column id=gained_min title="Delay gained (min)" fmt=num2 />
    <Column id=lost_2_min_share title="Trains losing 2+ min" fmt=pct1 />
    <Column id=arr_delay_min title="Avg. arrival delay (min)" fmt=num1 />
    <Column id=distance_km title="Distance (km)" fmt=num1 />
</DataTable>

## Segments where trains make up time

```sql best
select * from ${segments} where trains >= 100 order by gained_min limit 50
```

<DataTable data={best} search=true rows=15>
    <Column id=segment />
    <Column id=trains fmt=num0 />
    <Column id=gained_min title="Delay gained (min)" fmt=num2 />
    <Column id=arr_delay_min title="Avg. arrival delay (min)" fmt=num1 />
    <Column id=distance_km title="Distance (km)" fmt=num1 />
</DataTable>

<style>
  :global(.__evidence-leaflet-tile-layer__) {
    filter: grayscale(1) opacity(0.55);
  }
</style>
