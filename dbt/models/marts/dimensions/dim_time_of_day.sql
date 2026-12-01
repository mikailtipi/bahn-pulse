{#
  Minute of the day (1,440 rows), German local time. time_key = hour * 100 + minute.
  Rush hours: 06:00-08:59 and 16:00-18:59 (commuter peaks on weekdays; combine with
  dim_date.is_working_day_nationwide for weekday rush).
#}
WITH minutes AS (
    SELECT m
    FROM UNNEST(sequence(0, 1439)) AS t (m)
)

SELECT
    (m / 60) * 100 + m % 60 AS time_key,
    m AS minute_of_day,
    m / 60 AS hour,
    m % 60 AS minute,
    lpad(CAST(m / 60 AS varchar), 2, '0') || ':' || lpad(CAST(m % 60 AS varchar), 2, '0') AS time_label,
    CASE
        WHEN m < 5 * 60 THEN 'night'
        WHEN m < 6 * 60 THEN 'early_morning'
        WHEN m < 9 * 60 THEN 'morning_rush'
        WHEN m < 16 * 60 THEN 'daytime'
        WHEN m < 19 * 60 THEN 'evening_rush'
        WHEN m < 22 * 60 THEN 'evening'
        ELSE 'late_evening'
    END AS day_period,
    (m >= 6 * 60 AND m < 9 * 60) OR (m >= 16 * 60 AND m < 19 * 60) AS is_rush_hour
FROM minutes
