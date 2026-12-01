-- StaDa master data per EVA number; a new row when a snapshot differs (SCD2 source for dim_station).
{%- set payload = [
    'station_number', 'is_main', 'name', 'city', 'zipcode', 'federal_state', 'federal_state_code',
    'ifopt', 'product_line', 'segment', 'category', 'price_category', 'has_parking',
    'stepless_access', 'lon', 'lat'
] %}

{{ dv_sat(
    hk='hk_station',
    ts='snapshot_ts',
    payload=payload,
    source={
        'relation': ref('stg_stada__stations'),
        'columns': {'hk_station': 'hk_station', 'hashdiff': 'hashdiff', 'snapshot_ts': 'load_dts'},
        'where': 'true',
    },
) }}
