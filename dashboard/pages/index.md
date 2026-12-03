---
title: Bahn Pulse
---

How punctual are German trains, and **how good is Deutsche Bahn's own delay forecast**?
Bahn Pulse polls DB's live departure and arrival boards for all ~5,400 passenger stations,
keeps **every forecast version** in a bitemporal data warehouse, and compares each forecast
with what actually happened.

```sql period
select
    min(planned_date) as first_day,
    max(planned_date) as last_day,
    sum(arrivals) as arrivals,
    sum(on_time_arrivals) / sum(arrivals) as punctuality,
    sum(cancelled_arrivals) / sum(planned_arrivals) as cancellation_rate
from gold.gold_daily_punctuality
where is_complete_day
```

```sql forecast_30
select
    sum(abs_error_min_sum) / sum(forecasts) as mae_min,
    sum(missed_late) / sum(late) as missed_late_share
from gold.gold_forecast_horizon
where horizon_min = 30 and event_type = 'arr' and tier in (1, 2)
```

<BigValue data={period} value=arrivals title="Arrivals tracked" />
<BigValue data={period} value=punctuality fmt=pct1 title="On time (< 6 min, DB definition)" />
<BigValue data={period} value=cancellation_rate fmt=pct1 title="Cancelled" />
<BigValue data={forecast_30} value=mae_min fmt=num1 title="Forecast error 30 min before (min)" />
<BigValue data={forecast_30} value=missed_late_share fmt=pct0 title="Late trains DB still showed as on time, 30 min before" />

Complete days from <Value data={period} column=first_day /> to <Value data={period} column=last_day />.

## Punctuality per day

```sql daily
select
    planned_date,
    case segment
        when 'long_distance' then 'Long distance (ICE, IC, EC)'
        when 'regional' then 'Regional (RE, RB)'
        when 's_bahn' then 'S-Bahn'
        else 'Other' end as segment,
    sum(on_time_arrivals) / sum(arrivals) as punctuality
from gold.gold_daily_punctuality
where segment <> 'unknown' and is_complete_day
group by all
order by planned_date
```

<LineChart data={daily} x=planned_date y=punctuality series=segment yFmt=pct0 yMin=0.3 yMax=1 />

## Pages

- [Forecast accuracy](/forecasts): the headline. How the error shrinks as the train gets closer.
- [Punctuality](/punctuality): by day, hour, reason, and next to DB's official numbers.
- [Stations](/stations): map and table of all stations.
- [Weather](/weather): punctuality in rain, snow, wind and frost.
- [About the data](/about): method, honest limits, sources and licences.
