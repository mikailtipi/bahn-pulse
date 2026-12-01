{#
  Delay reasons: DB's cause codes (OpenBoards risCauseCodes) as they appear in the messages,
  one row per message (code + German text; one code can have two wordings), with our reason
  group and an English text from the seed delay_reason_codes. A code missing from the seed
  shows up as group 'unmapped' (test warns). Unknown member: no reason given.
#}
SELECT
    m.hk_message AS hk_delay_reason,
    m.code,
    m.text_de,
    coalesce(c.description_en, m.text_de) AS description_en,
    coalesce(c.reason_group, 'unmapped') AS reason_group
FROM {{ ref('hub_message') }} AS m
LEFT JOIN {{ ref('delay_reason_codes') }} AS c
    ON c.code = m.code
WHERE m.message_kind = 'cause_code'

UNION ALL

SELECT {{ hash_key(['CAST(NULL AS varchar)']) }}, NULL, NULL, 'No reason given', 'none'
