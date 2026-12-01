{#
  Operators by OpenBoards administration id, with the latest code and name (sat_operator;
  type 1). Several administration ids can belong to one company (DB Regio has one per region),
  so company_name is the level to group by. Unknown member: hash of NULL.
#}
WITH latest AS (
    SELECT
        hk_operator,
        max_by(operator_code, knowledge_ts) AS operator_code,
        max_by(operator_name, knowledge_ts) AS operator_name,
        max_by(company_name, knowledge_ts) AS company_name
    FROM {{ ref('sat_operator') }}
    GROUP BY hk_operator
)

SELECT
    h.hk_operator,
    h.administration_id,
    l.operator_code,
    coalesce(l.operator_name, h.administration_id) AS operator_name,
    coalesce(nullif(l.company_name, ''), l.operator_name, h.administration_id) AS company_name
FROM {{ ref('hub_operator') }} AS h
LEFT JOIN latest AS l
    ON l.hk_operator = h.hk_operator

UNION ALL

SELECT {{ hash_key(['CAST(NULL AS varchar)']) }}, NULL, NULL, 'Unknown', 'Unknown'
