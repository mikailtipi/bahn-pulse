# Lakehouse: Iceberg tables built by dbt (dbt-athena) from bronze.
# One Glue database per layer; dbt writes table data under s3://<lakehouse bucket>/<layer>/<table>/.

module "lakehouse_bucket" {
  source = "../modules/s3_bucket"

  name = "bahn-pulse-lakehouse-${random_id.suffix.hex}"
  # Iceberg keeps its own snapshots and deletes old data files on expiry/vacuum;
  # S3 versioning would keep those deleted files around and cost money for nothing.
  versioning = false
}

locals {
  lakehouse_layers = {
    staging        = "Staging models: parsed bronze with hash keys (step 11)"
    raw_vault      = "Data Vault 2.0 raw vault: hubs, links, satellites (step 12)"
    business_vault = "Business vault: delays, forecast errors, PIT and bridge tables (steps 14-15)"
    marts          = "Kimball marts: dimensions and facts (steps 16-17)"
    seeds          = "dbt seeds: reference data from the repository"
  }
}

resource "aws_glue_catalog_database" "lakehouse" {
  for_each = local.lakehouse_layers

  name         = "bahn_pulse_${each.key}"
  description  = each.value
  location_uri = "s3://${module.lakehouse_bucket.id}/bahn_pulse_${each.key}/" # dbt s3_data_naming = schema_table_unique
}

output "lakehouse_bucket" {
  description = "Bucket for Iceberg tables built by dbt."
  value       = module.lakehouse_bucket.id
}
