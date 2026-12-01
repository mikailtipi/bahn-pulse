{#
  Calendar days 2026-2027 (the range OpenHolidays covers), German local dates: facts derive
  date_key from the event time in Europe/Berlin.

  Holidays per federal state (OpenHolidays API, ODbL): arrays of state codes (DE-BY, ...), so a
  fact joins the station's state: contains(d.school_holiday_states, s.federal_state_code).
  Local public holidays (e.g. Augsburg's Friedensfest) are left out: they cover one city,
  not a state.
#}
WITH days AS (
    SELECT d AS date_day
    FROM UNNEST(sequence(DATE '2026-01-01', DATE '2027-12-31', INTERVAL '1' DAY)) AS t (d)
),

holidays AS (
    SELECT
        d.date_day,
        h.kind,
        h.name,
        h.nationwide,
        h.state_code
    FROM days AS d
    INNER JOIN {{ ref('stg_openholidays__holidays') }} AS h
        ON d.date_day BETWEEN h.start_date AND h.end_date
    WHERE h.regional_scope <> 'Local'
),

per_day AS (
    SELECT
        date_day,
        bool_or(kind = 'public' AND nationwide) AS is_public_holiday_nationwide,
        array_join(array_distinct(array_agg(CASE WHEN kind = 'public' AND nationwide THEN name END)), ', ')
            AS public_holiday_name,
        array_sort(array_distinct(filter(
            array_agg(CASE WHEN kind = 'public' AND state_code <> 'DE' THEN state_code END), x -> x IS NOT NULL
        ))) AS public_holiday_states,
        array_sort(array_distinct(filter(
            array_agg(CASE WHEN kind = 'school' AND state_code <> 'DE' THEN state_code END), x -> x IS NOT NULL
        ))) AS school_holiday_states
    FROM holidays
    GROUP BY date_day
)

SELECT
    CAST(date_format(d.date_day, '%Y%m%d') AS integer) AS date_key,
    d.date_day,
    year(d.date_day) AS year,
    quarter(d.date_day) AS quarter,
    month(d.date_day) AS month,
    date_format(d.date_day, '%M') AS month_name,
    date_format(d.date_day, '%Y-%m') AS year_month,
    year_of_week(d.date_day) AS iso_year,
    week(d.date_day) AS iso_week,
    day(d.date_day) AS day_of_month,
    day_of_week(d.date_day) AS day_of_week,
    date_format(d.date_day, '%W') AS day_name,
    day_of_week(d.date_day) >= 6 AS is_weekend,
    coalesce(p.is_public_holiday_nationwide, false) AS is_public_holiday_nationwide,
    nullif(p.public_holiday_name, '') AS public_holiday_name,
    coalesce(p.public_holiday_states, ARRAY[]) AS public_holiday_states,
    coalesce(p.school_holiday_states, ARRAY[]) AS school_holiday_states,
    cardinality(coalesce(p.school_holiday_states, ARRAY[])) AS school_holiday_state_count,
    day_of_week(d.date_day) < 6 AND NOT coalesce(p.is_public_holiday_nationwide, false) AS is_working_day_nationwide
FROM days AS d
LEFT JOIN per_day AS p
    ON p.date_day = d.date_day
