{#
  Business rule over sat_station_weather_warning: when was a DWD warning valid at a station?

  DWD never edits an alert: an Update or Cancel is a new alert that lists the old one in
  `references`. An alert is valid from its onset until it expires or until the first later
  alert references it (it was replaced or cancelled), whichever comes first. Cancel messages
  and preliminary information (severity_level 0) are not warnings themselves.
  valid_to is the end of DWD's validity, measured on DWD's clock (sent time), not our poll.

  One row per station and alert. Rebuilt on every run (a few hundred thousand rows a month).
#}
{{ config(materialized='table') }}

WITH replaced AS (
    SELECT r.ref_id AS warning_id, min(a.sent_utc) AS replaced_utc
    FROM {{ ref('stg_dwd__alerts') }} AS a
    CROSS JOIN UNNEST(a.references_ids) AS r (ref_id)
    GROUP BY r.ref_id
)

SELECT
    w.hk_station,
    w.hk_weather_warning,
    w.warning_id,
    w.event,
    w.event_group,
    w.severity,
    w.severity_level,
    coalesce(w.onset_utc, w.sent_utc) AS valid_from,
    least(
        coalesce(w.expires_utc, TIMESTAMP '9999-12-31 00:00:00'),
        coalesce(r.replaced_utc, TIMESTAMP '9999-12-31 00:00:00')
    ) AS valid_to,
    r.replaced_utc IS NOT NULL AS was_replaced,
    w.sent_utc
FROM {{ ref('sat_station_weather_warning') }} AS w
LEFT JOIN replaced AS r ON r.warning_id = w.warning_id
WHERE w.msg_type <> 'Cancel'
    AND w.severity_level > 0
    AND coalesce(w.onset_utc, w.sent_utc) < least(
        coalesce(w.expires_utc, TIMESTAMP '9999-12-31 00:00:00'),
        coalesce(r.replaced_utc, TIMESTAMP '9999-12-31 00:00:00')
    )
