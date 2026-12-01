# GTFS as Athena tables: one table per GTFS file over the JSON lines written by
# bahn_pulse.ingestion.gtfs_extract (gtfs_files/<table>/feed=<feed>/dt=<version date>/).
# JsonSerDe maps fields by name, so gtfs.de's column order does not matter. All columns are
# strings as in the feed; dbt staging casts them. "$path" names the feed version.

locals {
  gtfs_tables = {
    agency         = ["agency_id", "agency_name", "agency_url", "agency_timezone", "agency_lang"]
    stops          = ["stop_id", "stop_name", "stop_lat", "stop_lon", "location_type", "parent_station", "platform_code"]
    routes         = ["route_id", "agency_id", "route_short_name", "route_long_name", "route_type", "route_color", "route_text_color"]
    trips          = ["trip_id", "route_id", "service_id", "trip_headsign", "trip_short_name", "direction_id", "shape_id"]
    stop_times     = ["trip_id", "arrival_time", "departure_time", "stop_id", "stop_sequence", "stop_headsign", "pickup_type", "drop_off_type"]
    calendar       = ["service_id", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "start_date", "end_date"]
    calendar_dates = ["service_id", "date", "exception_type"]
    feed_info      = ["feed_publisher_name", "feed_publisher_url", "feed_lang", "feed_version", "feed_contact_email", "feed_contact_url"]
  }
}

resource "aws_glue_catalog_table" "gtfs" {
  for_each = local.gtfs_tables

  name          = "gtfs_${each.key}"
  database_name = aws_glue_catalog_database.bronze.name
  description   = "GTFS ${each.key}.txt from gtfs.de (DELFI e.V., CC BY 4.0), one row per line, every feed version"
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    "classification"              = "json"
    "projection.enabled"          = "true"
    "projection.feed.type"        = "enum"
    "projection.feed.values"      = "fv_free,rv_free"
    "projection.dt.type"          = "date"
    "projection.dt.format"        = "yyyy-MM-dd"
    "projection.dt.range"         = "${local.projection_start},NOW"
    "projection.dt.interval"      = "1"
    "projection.dt.interval.unit" = "DAYS"
    "storage.location.template"   = "s3://${module.bronze_bucket.id}/gtfs_files/${each.key}/feed=$${feed}/${local.dt_template}/"
  }

  partition_keys {
    name = "feed"
    type = "string"
  }

  partition_keys {
    name = "dt"
    type = "string"
  }

  storage_descriptor {
    location      = "s3://${module.bronze_bucket.id}/gtfs_files/${each.key}/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      serialization_library = "org.openx.data.jsonserde.JsonSerDe"
    }

    dynamic "columns" {
      for_each = each.value
      content {
        name = columns.value
        type = "string"
      }
    }
  }
}
