{#
  Junk dimension: the flags of a stop event in one small table (48 rows, every combination).
  Facts compute the key with macro stop_status_key from their own columns.
  final_time_type: REAL = actual time from DB, PREVIEW = last forecast stands in, SCHEDULE =
  no realtime data (see the honesty note in bsat_stop_delay).
#}
WITH combos AS (
    SELECT *
    FROM UNNEST(ARRAY['arr', 'dep']) AS a (event_type)
    CROSS JOIN UNNEST(ARRAY['REAL', 'PREVIEW', 'SCHEDULE']) AS b (final_time_type)
    CROSS JOIN UNNEST(ARRAY[false, true]) AS c (is_cancelled)
    CROSS JOIN UNNEST(ARRAY[false, true]) AS d (is_additional)
    CROSS JOIN UNNEST(ARRAY[false, true]) AS e (is_platform_changed)
)

SELECT
    {{ stop_status_key('event_type', 'final_time_type', 'is_cancelled', 'is_additional', 'is_platform_changed') }}
        AS stop_status_key,
    event_type,
    CASE event_type WHEN 'arr' THEN 'arrival' ELSE 'departure' END AS event_type_name,
    final_time_type,
    final_time_type = 'REAL' AS is_actual_time,
    is_cancelled,
    is_additional,
    is_platform_changed
FROM combos
