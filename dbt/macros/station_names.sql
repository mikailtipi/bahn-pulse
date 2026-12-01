{#
  Station name -> comparable tokens, for matching GTFS stops to StaDa stations.
  Drops what one source adds and the other does not: platform suffixes ("Gl. 1 Ri. Kassel"),
  S/U-Bahn prefixes, "Bahnhof"/"Bhf", "(FlixTrain)", "(tief)"; unifies Hauptbahnhof /
  Central Station / Hbf, Ostbahnhof / Ost, Haltepunkt / Hp and Str. / Strasse / Straße.
#}
{% macro station_name_tokens(column) -%}
filter(
    regexp_split(
        regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(
            lower({{ column }}),
            '(ost|west|nord|süd|stadt)bahnhof', '$1'),
            'haltepunkt', 'hp'),
            '\s+(gl\.?|gleis)\s*\d.*$', ''),
            '\s+ri\.\s.*$', ''),
            '\((flixtrain|tief|oben)\)', ''),
            'central station|hauptbahnhof', 'hbf'),
            'strasse|str\.', 'straße'),
            '\bstr\b', 'straße'),
        '[^a-z0-9äöüß]+'
    ),
    t -> t NOT IN ('', 's', 'u', 'bhf', 'bahnhof', 'bf')
)
{%- endmacro %}
