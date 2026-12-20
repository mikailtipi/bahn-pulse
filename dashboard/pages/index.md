---
title: Bahn Pulse
---

```sql forecast_30
select
    sum(abs_error_min_sum) / sum(forecasts) as mae_min,
    sum(missed_late) / sum(late) as missed_late_share
from gold.gold_forecast_horizon
where horizon_min = 30 and event_type = 'arr' and tier in (1, 2)
```

<div class="my-6 rounded-xl border-l-8 border-primary bg-base-200 px-6 py-5">
<p class="text-sm font-semibold uppercase tracking-wide text-primary">The headline</p>
<p class="mt-1 text-2xl font-bold leading-snug text-base-heading">
At Germany's busiest stations, <Value data={forecast_30} column=missed_late_share fmt=pct0 /> of the trains that arrived 6+ minutes late were still shown as "on time" 30 minutes before they arrived.
</p>
<p class="mt-2 text-base-content-muted">
Deutsche Bahn's live delay forecast catches up with a delay; it rarely sees one coming.
</p>
</div>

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

<BigValue data={period} value=arrivals fmt=num0 title="Arrivals tracked" />
<BigValue data={period} value=punctuality fmt=pct1 title="On time (< 6 min, DB definition)" />
<BigValue data={period} value=cancellation_rate fmt=pct1 title="Cancelled" />
<BigValue data={forecast_30} value=mae_min fmt=num1 title="Forecast error 30 min before (min)" />

Complete days from <Value data={period} column=first_day fmt="d mmm yyyy" /> to <Value data={period} column=last_day fmt="d mmm yyyy" />.

## One train, every forecast

The warehouse keeps each delay forecast (in minutes) DB showed, with the time we saw it. Pick a train: the line is
what the departure board said about its delay at each moment in the last three hours, the red
line is the delay it really had. The examples are chosen by rule from the last two weeks
(long-distance arrivals at the 108 biggest stations, 15 to 90 minutes late): eight where the
forecast an hour before still said "on time", and four where it was right early.

```sql example_list
select distinct
    example_id,
    case example_group when 'missed' then 'Missed: ' else 'Predicted: ' end || example_label as example_label
from gold.gold_forecast_examples
order by example_id
```

<Dropdown data={example_list} name=example value=example_id label=example_label defaultValue={1} title="Train" />

```sql example_info
select
    any_value(example_label) as example_label,
    any_value(final_delay_min) as final_delay_min,
    any_value(forecast_60_min) as forecast_60_min,
    count(*) as versions
from gold.gold_forecast_examples
where example_id = ${inputs.example.value}
```

```sql example_history
with v as (
    select minutes_from_arrival, forecast_delay_min
    from gold.gold_forecast_examples
    where example_id = ${inputs.example.value}
)
select minutes_from_arrival, forecast_delay_min from v
union all
-- carry the last forecast up to the arrival, so the step line ends at 0
select 0, arg_max(forecast_delay_min, minutes_from_arrival) from v
order by minutes_from_arrival
```

<LineChart
    data={example_history}
    x=minutes_from_arrival
    y=forecast_delay_min
    step=true
    markers=true
    markerSize=5
    xMin={-180}
    xMax={0}
    xAxisTitle="minutes before the actual arrival"
    yFmt=num0
    colorPalette={['#1455c0']}
    title={example_info[0]?.example_label}
>
    <ReferenceLine y={example_info[0]?.final_delay_min} label="Actual delay" color=negative lineType=solid />
    <ReferenceLine x=-60 label="1 hour before" color=base-content-muted />
</LineChart>

An hour before arrival the board said <Value data={example_info} column=forecast_60_min fmt=num0 /> min;
the train arrived <Value data={example_info} column=final_delay_min fmt=num0 /> min late.
DB changed this forecast <Value data={example_info} column=versions /> times in the window shown.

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

S-Bahn trains are on time most days, long-distance trains only about every second arrival.

<LineChart
    data={daily}
    x=planned_date
    y=punctuality
    series=segment
    yFmt=pct0
    yMin=0.3
    yMax=1
    seriesColors={{'Long distance (ICE, IC, EC)': '#ec0016', 'Regional (RE, RB)': '#1455c0', 'S-Bahn': '#00a099', 'Other': '#878c96'}}
/>

## Pages

- [Forecast accuracy](/forecasts): the headline. How the error shrinks as the train gets closer.
- [Punctuality](/punctuality): by day, hour, reason, and next to DB's official numbers.
- [Stations](/stations): map and table of all stations.
- [Network](/network): which line segments add the most delay.
- [Weather](/weather): punctuality in rain, snow, wind and frost.
- [About the data](/about): method, honest limits, sources and licences.
