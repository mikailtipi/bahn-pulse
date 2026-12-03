# Query layer over bronze: Glue Data Catalog tables + an Athena workgroup.
# Raw tables expose each bronze line as one string column (`line`), so bronze stays truly raw;
# readable views (sql/athena/*.sql, applied by `python -m bahn_pulse.athena.apply_views`)
# parse the JSON. Partition projection finds dt/hour partitions without a crawler.

module "athena_results_bucket" {
  source = "../modules/s3_bucket"

  name            = "bahn-pulse-athena-results-${random_id.suffix.hex}"
  versioning      = false
  expiration_days = 7 # query results are scratch data
  force_destroy   = true
}

resource "aws_athena_workgroup" "main" {
  name          = "bahn-pulse"
  force_destroy = true

  configuration {
    enforce_workgroup_configuration    = true
    publish_cloudwatch_metrics_enabled = true
    bytes_scanned_cutoff_per_query     = 10737418240 # 10 GB, at most ~$0.05 per query

    result_configuration {
      output_location = "s3://${module.athena_results_bucket.id}/results/"
      encryption_configuration {
        encryption_option = "SSE_S3"
      }
    }
  }
}

resource "aws_glue_catalog_database" "bronze" {
  name        = "bahn_pulse_bronze"
  description = "Raw bronze files on S3 (one JSON document per line), plus readable views"
}

locals {
  # table name => where its files live under the bronze bucket, and whether keys have hour=
  bronze_line_tables = {
    openboards_boards_raw = {
      prefix  = "openboards/boards"
      hourly  = true
      comment = "One line per OpenBoards API call (request metadata + raw response)"
    }
    openmeteo_hourly_raw = {
      prefix  = "openmeteo/hourly"
      hourly  = false
      comment = "One line per Open-Meteo call (50 grid cells x 24 hours)"
    }
    stada_stations_raw = {
      prefix  = "stada/stations"
      hourly  = true
      comment = "One StaDa stations response per file"
    }
    dwd_alerts_raw = {
      prefix  = "dwd_files/alerts"
      hourly  = true
      comment = "DWD CAP warnings as JSON lines, one alert per line (bahn_pulse.ingestion.dwd_extract)"
    }
    fasta_facilities_raw = {
      prefix  = "fasta/facilities"
      hourly  = true
      comment = "One FaSta poll (all elevators and escalators) per file, every 15 min"
    }
    holidays_school_raw = {
      prefix  = "openholidays/school_holidays"
      hourly  = true
      comment = "OpenHolidays school holidays snapshot (one per file)"
    }
    holidays_public_raw = {
      prefix  = "openholidays/public_holidays"
      hourly  = true
      comment = "OpenHolidays public holidays snapshot (one per file)"
    }
  }
  projection_start = "2026-11-20"
  dt_template      = "dt=$${dt}"
  hour_template    = "hour=$${hour}"
}

resource "aws_glue_catalog_table" "bronze_lines" {
  for_each = local.bronze_line_tables

  name          = each.key
  database_name = aws_glue_catalog_database.bronze.name
  description   = each.value.comment
  table_type    = "EXTERNAL_TABLE"

  parameters = merge(
    {
      "classification"              = "text"
      "projection.enabled"          = "true"
      "projection.dt.type"          = "date"
      "projection.dt.format"        = "yyyy-MM-dd"
      "projection.dt.range"         = "${local.projection_start},NOW"
      "projection.dt.interval"      = "1"
      "projection.dt.interval.unit" = "DAYS"
      "storage.location.template" = (
        each.value.hourly
        ? "s3://${module.bronze_bucket.id}/${each.value.prefix}/${local.dt_template}/${local.hour_template}/"
        : "s3://${module.bronze_bucket.id}/${each.value.prefix}/${local.dt_template}/"
      )
    },
    each.value.hourly ? {
      "projection.hour.type"   = "integer"
      "projection.hour.range"  = "0,23"
      "projection.hour.digits" = "2"
    } : {}
  )

  partition_keys {
    name = "dt"
    type = "string"
  }

  dynamic "partition_keys" {
    for_each = each.value.hourly ? [1] : []
    content {
      name = "hour"
      type = "string"
    }
  }

  storage_descriptor {
    location      = "s3://${module.bronze_bucket.id}/${each.value.prefix}/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      serialization_library = "org.apache.hadoop.hive.serde2.lazy.LazySimpleSerDe"
      parameters = {
        "field.delim" = "\u0001" # never in JSON text, so the whole line is one column
      }
    }

    columns {
      name    = "line"
      type    = "string"
      comment = "One raw JSON document"
    }
  }
}
