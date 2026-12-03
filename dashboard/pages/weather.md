---
title: Weather
---

Arrival punctuality by the weather at the station in that hour (Open-Meteo, 0.05° grid).
Only a few weeks of data so far, so rare weather (snow, storms) has few arrivals behind it;
bands with fewer than 500 arrivals are left out. DWD warning: the highest official warning
of the Deutscher Wetterdienst valid at the station in that hour (minor = Wetterwarnung,
moderate = markante Warnung, severe = Unwetter). Late November is mostly frost and slippery-road
warnings, which barely move punctuality so far.

```sql weather
select * from gold.gold_weather_impact
```

```sql by_band
select 'Precipitation' as factor, precipitation_band as band,
    sum(arrivals) as arrivals, sum(on_time_arrivals) / sum(arrivals) as punctuality
from ${weather} group by all
union all
select 'Wind', wind_band, sum(arrivals), sum(on_time_arrivals) / sum(arrivals) from ${weather} group by all
union all
select 'Temperature', temperature_band, sum(arrivals), sum(on_time_arrivals) / sum(arrivals) from ${weather} group by all
union all
select 'Snow', snow_band, sum(arrivals), sum(on_time_arrivals) / sum(arrivals) from ${weather} group by all
union all
select 'DWD warning', warning_level_name, sum(arrivals), sum(on_time_arrivals) / sum(arrivals) from ${weather} group by all
order by factor, band
```

```sql bands
select factor, band, arrivals, punctuality
from ${by_band}
where arrivals >= 500
order by factor, case band
    when 'below -5' then 1 when '-5 to 0' then 2 when '0 to 5' then 3 when '5 to 15' then 4
    when 'none' then 1 when 'light' then 2 when 'moderate' then 3 when 'heavy' then 4
    when 'no snow' then 1 when 'snow' then 2
    when 'below 50' then 1 when 'gusts 50-61' then 2 when 'storm 62-74' then 3
    when 'severe storm 75-88' then 4 when 'hurricane-force 89+' then 5
    when 'minor' then 2 when 'moderate' then 3 when 'severe' then 4 when 'extreme' then 5
    else 9 end, band
```

<DataTable data={bands} groupBy=factor>
    <Column id=band />
    <Column id=arrivals fmt=num0 />
    <Column id=punctuality title="On time" fmt=pct1 />
</DataTable>
