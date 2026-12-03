variable "region" {
  description = "AWS region."
  type        = string
  default     = "eu-central-1"
}

variable "poller_enabled" {
  description = "Switch the OpenBoards poller schedules on or off without destroying anything."
  type        = bool
  default     = true
}

variable "dbt_enabled" {
  description = "Switch the nightly Dagster run (dbt build) on or off without destroying anything."
  type        = bool
  default     = true
}

variable "dagster_image_tag" {
  description = "Tag of the Dagster image in ECR (scripts/dagster_image_tag.sh). null = newest image."
  type        = string
  default     = null
}
