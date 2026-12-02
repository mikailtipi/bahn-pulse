{#
  DB publishes a month's punctuality early in the next month; config/ref_db_official_punctuality.csv
  is updated by hand. Warn when the newest month is more than two months old: time to add one
  and run the seed.
#}
{{ config(severity='warn') }}

SELECT max(month) AS newest_month
FROM {{ ref('ref_db_official_punctuality') }}
HAVING CAST(date_parse(max(month) || '-01', '%Y-%m-%d') AS date)
    < date_trunc('month', current_date) - INTERVAL '2' MONTH
