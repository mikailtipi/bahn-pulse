-- GTFS stop attributes per feed version; a new row when a version changes them.
{{ dv_sat(
    hk='hk_gtfs_stop',
    ts='feed_version_ts',
    payload=['feed', 'stop_name', 'lat', 'lon', 'location_type', 'parent_station', 'platform_code'],
    source={
        'relation': ref('stg_gtfs__stops'),
        'columns': {'hk_gtfs_stop': 'hk_gtfs_stop', 'hashdiff': 'hashdiff', 'feed_version_ts': 'feed_version_ts'},
        'where': 'true',
    },
) }}
