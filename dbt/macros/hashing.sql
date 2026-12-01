{#
  Data Vault 2.0 hashing on Athena (Trino SQL). datavault4dbt has no Athena support, so the
  hash rules live here, in one place:
  - every column is cast to varchar and trimmed; empty strings count as NULL;
  - NULL becomes '^^' so (a, NULL) and (NULL, a) hash differently;
  - columns are joined with '||';
  - MD5, as 32 lowercase hex characters.
  Hash keys also upper-case business keys (case-insensitive keys); hashdiffs keep the case,
  because a changed letter in a payload is a real change.
#}

{% macro _hash_input(columns, upper) -%}
concat_ws('||'
{%- for column in columns %},
    coalesce(nullif({% if upper %}upper({% endif %}trim(cast({{ column }} AS varchar)){% if upper %}){% endif %}, ''), '^^')
{%- endfor %}
)
{%- endmacro %}

{% macro hash_key(columns) -%}
lower(to_hex(md5(to_utf8({{ _hash_input(columns, true) }}))))
{%- endmacro %}

{% macro hashdiff(columns) -%}
lower(to_hex(md5(to_utf8({{ _hash_input(columns, false) }}))))
{%- endmacro %}
