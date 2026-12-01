{#
  Data Vault 2.0 load patterns for Athena/Iceberg (insert-only, idempotent).
  datavault4dbt has no Athena support; these cover what this project needs and no more.

  A source is a dict:
    relation  - anything FROM accepts (a ref, or a parenthesised subquery)
    columns   - {target column: source expression}; must include the hash key(s)
    where     - row filter, usually dv_window_filter(...)
#}


{#
  Hub: one row per business key, first time seen. Several sources (e.g. hub_station from
  OpenBoards events and from StaDa) are unioned. Rows with a NULL business key are skipped:
  NULL keys stay in links as the "unknown" key (hash_key of NULL) and become the unknown member
  of the dimensions.
#}
{% macro dv_hub(hk, business_keys, sources, target_where='true') %}
WITH src AS (
    {%- for s in sources %}
    SELECT
        {{ s.columns[hk] }} AS {{ hk }},
        {%- for bk in business_keys %}
        {{ s.columns[bk] }} AS {{ bk }},
        {%- endfor %}
        load_dts,
        record_source
    FROM {{ s.relation }}
    WHERE ({{ s.where }})
        {%- for bk in business_keys %}
        AND {{ s.columns[bk] }} IS NOT NULL
        {%- endfor %}
    {%- if not loop.last %}
    UNION ALL
    {%- endif %}
    {%- endfor %}
),

first_seen AS (
    SELECT
        {{ hk }},
        {%- for bk in business_keys %}
        min_by({{ bk }}, load_dts) AS {{ bk }},
        {%- endfor %}
        min(load_dts) AS load_dts,
        min_by(record_source, load_dts) AS record_source
    FROM src
    GROUP BY {{ hk }}
)

SELECT f.*
FROM first_seen AS f
{%- if is_incremental() %}
WHERE NOT EXISTS (SELECT 1 FROM {{ this }} AS t WHERE t.{{ hk }} = f.{{ hk }} AND ({{ target_where }}))
{%- endif %}
{% endmacro %}


{#
  Link: one row per relationship (combination of hub keys, plus dependent child keys if any),
  first time seen. Same pattern as a hub; `keys` are the hub hash keys and dependent child keys.

  target_where (hubs and links): limits the "already loaded?" check to recent rows. Only for keys
  that cannot come back after a while, e.g. anything containing a trip (journeyId has the date):
  the check then reads days of keys, not the whole table, and Iceberg skips the older files.
#}
{% macro dv_link(hk, keys, sources, target_where='true') %}
WITH src AS (
    {%- for s in sources %}
    SELECT
        {{ s.columns[hk] }} AS {{ hk }},
        {%- for k in keys %}
        {{ s.columns[k] }} AS {{ k }},
        {%- endfor %}
        load_dts,
        record_source
    FROM {{ s.relation }}
    WHERE {{ s.where }}
    {%- if not loop.last %}
    UNION ALL
    {%- endif %}
    {%- endfor %}
),

first_seen AS (
    SELECT
        {{ hk }},
        {%- for k in keys %}
        min_by({{ k }}, load_dts) AS {{ k }},
        {%- endfor %}
        min(load_dts) AS load_dts,
        min_by(record_source, load_dts) AS record_source
    FROM src
    GROUP BY {{ hk }}
)

SELECT f.*
FROM first_seen AS f
{%- if is_incremental() %}
WHERE NOT EXISTS (SELECT 1 FROM {{ this }} AS t WHERE t.{{ hk }} = f.{{ hk }} AND ({{ target_where }}))
{%- endif %}
{% endmacro %}


{#
  Satellite: a new row only when the payload (hashdiff) differs from the previous version of
  the same key. Versions are ordered by `ts` (for OpenBoards: the poll time = knowledge time).

  Idempotent with overlapping windows: per key, only staging rows newer than the key's latest
  satellite row are considered, and they are compared with that latest row first.
  target_where limits how much of the satellite is read for "latest row per key" (for example
  the last few days of a satellite partitioned by day(ts)); keys whose latest row is older than
  that count as new.

  Columns of the result: hk, hashdiff, ts column, load_dts, record_source, payload.
#}
{% macro dv_sat(hk, ts, payload, source, hashdiff_expr=none, target_where='true') %}
WITH stg AS (
    SELECT
        {{ source.columns[hk] }} AS {{ hk }},
        {%- if hashdiff_expr %}
        {{ hashdiff_expr }} AS hashdiff,
        {%- else %}
        {{ source.columns['hashdiff'] }} AS hashdiff,
        {%- endif %}
        {{ source.columns[ts] }} AS {{ ts }},
        load_dts,
        record_source,
        {%- for p in payload %}
        {{ source.columns.get(p, p) }} AS {{ p }}{% if not loop.last %},{% endif %}
        {%- endfor %}
    FROM {{ source.relation }}
    WHERE {{ source.where }}
),

-- one row per key and timestamp (the same version can arrive twice, e.g. two overlapping polls)
stg_one AS (
    SELECT *
    FROM (
        SELECT
            *,
            row_number() OVER (PARTITION BY {{ hk }}, {{ ts }} ORDER BY load_dts, hashdiff) AS rn
        FROM stg
    )
    WHERE rn = 1
),

{%- if is_incremental() %}

latest AS (
    SELECT {{ hk }}, hashdiff, {{ ts }}
    FROM (
        SELECT
            {{ hk }},
            hashdiff,
            {{ ts }},
            row_number() OVER (PARTITION BY {{ hk }} ORDER BY {{ ts }} DESC) AS rn
        FROM {{ this }}
        WHERE ({{ target_where }})
            AND {{ hk }} IN (SELECT {{ hk }} FROM stg_one)
    )
    WHERE rn = 1
),

candidates AS (
    SELECT s.*
    FROM stg_one AS s
    LEFT JOIN latest AS l ON l.{{ hk }} = s.{{ hk }}
    WHERE l.{{ hk }} IS NULL OR s.{{ ts }} > l.{{ ts }}
),

sequence AS (
    SELECT
        {{ hk }}, hashdiff, {{ ts }}, true AS is_existing,
        NULL AS load_dts, NULL AS record_source
        {%- for p in payload %}, NULL AS {{ p }}{% endfor %}
    FROM latest
    UNION ALL
    SELECT
        {{ hk }}, hashdiff, {{ ts }}, false AS is_existing,
        load_dts, record_source
        {%- for p in payload %}, {{ p }}{% endfor %}
    FROM candidates
),

{%- else %}

sequence AS (
    SELECT *, false AS is_existing FROM stg_one
),

{%- endif %}

-- Athena re-reads a CTE for every reference, so the payload travels through one pass
compared AS (
    SELECT
        *,
        lag(hashdiff) OVER (PARTITION BY {{ hk }} ORDER BY {{ ts }}) AS previous_hashdiff
    FROM sequence
)

SELECT
    {{ hk }},
    hashdiff,
    {{ ts }},
    load_dts,
    record_source
    {%- for p in payload %},
    {{ p }}
    {%- endfor %}
FROM compared
WHERE NOT is_existing
    AND (previous_hashdiff IS NULL OR previous_hashdiff <> hashdiff)
{% endmacro %}
