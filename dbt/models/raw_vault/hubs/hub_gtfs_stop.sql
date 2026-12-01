-- GTFS stops. gtfs.de stop_ids (opaque, e.g. "68ld") change with every weekly export and old
-- ids are reused, so the business key is (feed_version_date, stop_id). Mapped to EVA stations
-- per version in the Business Vault (bv_station_gtfs_match).
{{ dv_hub('hk_gtfs_stop', ['feed_version_date', 'stop_id'], [
    {'relation': ref('stg_gtfs__stops'),
     'columns': {'hk_gtfs_stop': 'hk_gtfs_stop', 'feed_version_date': 'feed_version_date', 'stop_id': 'stop_id'},
     'where': 'true'},
]) }}
