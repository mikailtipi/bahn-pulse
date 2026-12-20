---
title: Forecast accuracy
---

For every arrival and departure that ended with DB's actual time, we take **the forecast DB
showed N minutes before the train really arrived or left**, and compare it with the actual
delay. One forecast per stop and horizon. Stations polled every 2 or 10 minutes (tiers 1 and 2,
the 432 biggest stations); the hourly tier 3 is too coarse for short horizons.

<ButtonGroup name=event_type title="Stop event">
    <ButtonGroupItem valueLabel="Arrivals" value="arr" default />
    <ButtonGroupItem valueLabel="Departures" value="dep" />
</ButtonGroup>

<ButtonGroup name=tiers title="Stations">
    <ButtonGroupItem valueLabel="Tiers 1 + 2 (432 stations)" value="1, 2" default />
    <ButtonGroupItem valueLabel="Tier 1 (108 biggest, 2 min polls)" value="1" />
    <ButtonGroupItem valueLabel="Tier 2 (324, 10 min polls)" value="2" />
</ButtonGroup>

```sql horizon
select
    horizon_min,
    case segment
        when 'long_distance' then 'Long distance'
        when 'regional' then 'Regional'
        when 's_bahn' then 'S-Bahn'
        else 'Other' end as segment,
    sum(forecasts) as forecasts,
    sum(abs_error_min_sum) / sum(forecasts) as mae_min,
    sum(error_min_sum) / sum(forecasts) as bias_min,
    sum(within_1_min) / sum(forecasts) as within_1_min,
    sum(missed_late) / sum(late) as missed_late_share
from gold.gold_forecast_horizon
where event_type = '${inputs.event_type}' and tier in (${inputs.tiers}) and segment <> 'unknown'
group by all
order by horizon_min
```

```sql horizon_all
select
    horizon_min,
    sum(forecasts) as forecasts,
    sum(abs_error_min_sum) / sum(forecasts) as mae_min,
    sum(error_min_sum) / sum(forecasts) as bias_min,
    sum(within_1_min) / sum(forecasts) as within_1_min,
    sum(missed_late) / sum(late) as missed_late_share
from gold.gold_forecast_horizon
where event_type = '${inputs.event_type}' and tier in (${inputs.tiers})
group by all
order by horizon_min
```

## The error shrinks as the train gets closer

Mean absolute error of the forecast, in minutes, by how long before the actual arrival (or
departure) it was shown. For arrivals at tiers 1 + 2, DB is about 3 minutes off 30 minutes out and about 1 minute off 2 minutes out.

<LineChart data={horizon} x=horizon_min y=mae_min series=segment xAxisTitle="minutes before the actual arrival" yAxisTitle="mean absolute error (min)" yFmt=num1 seriesColors={{'Long distance': '#ec0016', 'Regional': '#1455c0', 'S-Bahn': '#00a099', 'Other': '#878c96'}} />

## DB is optimistic

Signed error (forecast minus actual). Below zero: the forecast promised less delay than the
train then had. The bias is negative at every horizon: DB's forecast catches up with a delay
instead of predicting it.

<LineChart data={horizon} x=horizon_min y=bias_min series=segment xAxisTitle="minutes before the actual arrival" yAxisTitle="forecast minus actual (min)" yFmt=num1 seriesColors={{'Long distance': '#ec0016', 'Regional': '#1455c0', 'S-Bahn': '#00a099', 'Other': '#878c96'}} />

## How many late trains were announced as late?

Of the trains that arrived 6 or more minutes late, the share that DB still showed as less than
6 minutes late N minutes before arrival.

<LineChart data={horizon} x=horizon_min y=missed_late_share series=segment xAxisTitle="minutes before the actual arrival" yFmt=pct0 yMin=0 yMax=1 seriesColors={{'Long distance': '#ec0016', 'Regional': '#1455c0', 'S-Bahn': '#00a099', 'Other': '#878c96'}} />

<DataTable data={horizon_all} title="All segments, selected stop events and stations">
    <Column id=horizon_min title="Minutes before" />
    <Column id=forecasts fmt=num0 />
    <Column id=mae_min title="Mean abs. error (min)" fmt=num2 />
    <Column id=bias_min title="Bias (min)" fmt=num2 />
    <Column id=within_1_min title="Within 1 min" fmt=pct0 />
    <Column id=missed_late_share title="Late, shown as on time" fmt=pct0 />
</DataTable>

**How to read it.** Knowledge time is the time we polled the board, not the time DB published
the forecast (OpenBoards has no publish time), so a forecast can be up to one poll interval
older than shown here (2 min at tier 1, 10 min at tier 2). Forecasts after which a stop was
cancelled are left out.
