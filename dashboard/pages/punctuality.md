---
title: Punctuality
---

Arrivals at every station, DB's definition: **on time = less than 6 minutes late**,
cancelled stops left out of the rate.

```sql by_segment
select
    case segment
        when 'long_distance' then 'Long distance (ICE, IC, EC)'
        when 'regional' then 'Regional (RE, RB)'
        when 's_bahn' then 'S-Bahn'
        else 'Other' end as segment,
    sum(arrivals) as arrivals,
    sum(on_time_arrivals) / sum(arrivals) as punctuality,
    sum(delay_min_sum) / sum(arrivals) as avg_delay_min,
    sum(late_15_arrivals) / sum(arrivals) as late_15_share,
    sum(cancelled_arrivals) / sum(planned_arrivals) as cancellation_rate
from gold.gold_daily_punctuality
where segment <> 'unknown' and is_complete_day
group by all
order by arrivals desc
```

<DataTable data={by_segment}>
    <Column id=segment />
    <Column id=arrivals fmt=num0 />
    <Column id=punctuality title="On time" fmt=pct1 />
    <Column id=avg_delay_min title="Avg. delay (min)" fmt=num1 />
    <Column id=late_15_share title="15+ min late" fmt=pct1 />
    <Column id=cancellation_rate title="Cancelled" fmt=pct1 />
</DataTable>

## Over the day

```sql hourly
select
    hour_local,
    case when is_weekend then 'Weekend' else 'Weekday' end as day_type,
    sum(on_time_arrivals) / sum(arrivals) as punctuality,
    sum(arrivals) as arrivals
from gold.gold_hourly_profile
group by all
order by hour_local
```

<LineChart data={hourly} x=hour_local y=punctuality series=day_type yFmt=pct0 xAxisTitle="planned arrival hour (local time)" />

## Next to DB's official numbers

DB publishes a monthly punctuality for its own trains (all intermediate and final stops).
We compute the same scope: arrivals of DB-operated trains. A month only compares fairly once
it is complete in our data and DB has published it. Data collection started on 24 November 2026,
so December 2026 is the first full month. For orientation, DB's latest published month
(October 2026): Fernverkehr 56.2 %, Nahverkehr 87.1 %, Personenverkehr 86.4 %.

```sql official
select
    strftime(month_start, '%Y-%m') as month,
    segment,
    arrivals,
    punctuality_pct / 100 as ours,
    try_cast(official_punctuality_pct as double) / 100 as official,
    try_cast(gap_pp as double) as gap_pp,
    is_complete_month
from gold.agg_punctuality_vs_official
order by month, segment
```

<DataTable data={official}>
    <Column id=month />
    <Column id=segment />
    <Column id=arrivals fmt=num0 />
    <Column id=ours title="Bahn Pulse" fmt=pct1 />
    <Column id=official title="DB official" fmt=pct1 />
    <Column id=gap_pp title="Gap (pp)" fmt=num1 />
    <Column id=is_complete_month title="Complete month" />
</DataTable>

## Reasons DB gives

Stop events with a delay or cancellation reason from DB, grouped into our own categories.

```sql reasons
select
    upper(left(reason_group, 1)) || replace(substr(reason_group, 2), '_', ' ') as reason_group,
    sum(events) as events,
    sum(delay_min_sum) / sum(not_cancelled_events) as avg_delay_min,
    sum(cancelled_events) / sum(events) as cancelled_share
from gold.gold_delay_reasons
group by all
order by events desc
```

<BarChart data={reasons} x=reason_group y=events swapXY=true sort=false />

<DataTable data={reasons}>
    <Column id=reason_group title="Reason group" />
    <Column id=events fmt=num0 />
    <Column id=avg_delay_min title="Avg. delay (min)" fmt=num1 />
    <Column id=cancelled_share title="Cancelled" fmt=pct1 />
</DataTable>
