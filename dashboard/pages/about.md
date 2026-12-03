---
title: About the data
---

## Method

- **Realtime:** DB OpenBoards (DB API Marketplace), departures and arrivals for every passenger
  station. The 108 biggest stations are polled every 2 minutes, the next 324 every 10 minutes,
  all others hourly.
- **Every forecast version is kept.** A new version is stored whenever the forecast time,
  platform or status of a stop changes. The warehouse is bitemporal: event time (when the
  train arrives), knowledge time (when we saw the forecast) and load time.
- **Final delay** uses DB's actual time (`REAL`) where DB reported one (about 92 % of stops);
  otherwise the last forecast, flagged.
- **Punctuality** follows DB's definition: on time = less than 6 minutes late.
- Data Vault 2.0 (Raw + Business Vault) on Apache Iceberg in AWS (Athena, dbt), Kimball marts,
  this static snapshot exported from the gold tables.

## Honest limits

- **Knowledge time is our poll time**, not DB's publish time: OpenBoards has no such field.
  Its precision is the station's poll interval (2, 10 or 60 minutes).
- DB's own data has oddities we keep as delivered, e.g. about 30 stops a day whose actual time
  is exactly 2 or 24 hours before the plan.
- Very large stations return more trains than one board holds; their S-Bahn and regional
  window ends earlier than the long-distance one.
- Only what DB's boards show: German stations, rail only.

## Sources and licences

- Realtime: Deutsche Bahn, **DB OpenBoards** via the DB API Marketplace.
- Station data: DB **StaDa** (station master data).
- Timetable: **DELFI e.V. via gtfs.de**, CC BY 4.0 (shapes ODbL).
- Weather: **Open-Meteo**, CC BY 4.0.
- Holidays: **© OpenHolidays API contributors**, ODbL.
- Weather warnings: **Quelle: Deutscher Wetterdienst**.
- Map tiles: © OpenStreetMap contributors (ODbL).
- Official punctuality: Deutsche Bahn, "Pünktlichkeitswerte".

Code: [github.com/mikailtipi/bahn-pulse](https://github.com/mikailtipi/bahn-pulse)

```sql snapshot
select max(exported_at_utc) as exported_at from gold.export_info
```

Snapshot exported <Value data={snapshot} column=exported_at /> UTC.
