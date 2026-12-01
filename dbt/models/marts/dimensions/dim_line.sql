{#
  Lines (e.g. RB10, S8). Long-distance trains have no line name and point to the unknown
  member (hk_line = hash of NULL), labelled "no line".
#}
SELECT
    hk_line,
    line_name,
    regexp_extract(line_name, '^[A-Za-z]+') AS line_prefix
FROM {{ ref('hub_line') }}

UNION ALL

SELECT {{ hash_key(['CAST(NULL AS varchar)']) }}, 'no line', NULL
