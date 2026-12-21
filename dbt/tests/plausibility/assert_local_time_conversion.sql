{#
  to_local() against known German wall times: winter (+1 h), summer (+2 h), both sides of the two
  DST switches of 2027, and a day change.
#}
WITH cases (utc_ts, expected_local) AS (
    VALUES
    (TIMESTAMP '2026-12-06 15:36:00', TIMESTAMP '2026-12-06 16:36:00'),
    (TIMESTAMP '2026-12-06 23:30:00', TIMESTAMP '2026-12-07 00:30:00'),
    (TIMESTAMP '2027-03-28 00:59:00', TIMESTAMP '2027-03-28 01:59:00'),
    (TIMESTAMP '2027-03-28 01:00:00', TIMESTAMP '2027-03-28 03:00:00'),
    (TIMESTAMP '2027-07-01 12:00:00', TIMESTAMP '2027-07-01 14:00:00'),
    (TIMESTAMP '2027-10-31 00:59:00', TIMESTAMP '2027-10-31 02:59:00'),
    (TIMESTAMP '2027-10-31 01:00:00', TIMESTAMP '2027-10-31 02:00:00')
)

SELECT
    utc_ts,
    expected_local,
    {{ to_local('utc_ts') }} AS actual_local
FROM cases
WHERE {{ to_local('utc_ts') }} <> expected_local
