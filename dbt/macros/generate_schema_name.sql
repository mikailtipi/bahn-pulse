{#
  Use the configured schema (= Glue database) as it is. dbt's default would prefix it with the
  target schema (bahn_pulse_staging_bahn_pulse_raw_vault); our Glue databases are created by
  Terraform with fixed names, one per layer.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
