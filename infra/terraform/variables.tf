variable "aws_region" {
  description = "Region for every Terraform-managed backup bucket and the upload identity."
  type        = string
  nullable    = false

  validation {
    condition     = length(trimspace(var.aws_region)) > 0
    error_message = "aws_region must not be empty."
  }
}

variable "backup_iam_user_name" {
  description = "IAM user used by the backup container. Its access key is created manually after apply."
  type        = string
  default     = "postgres-backup"
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9+=,.@_-]{1,64}$", var.backup_iam_user_name))
    error_message = "backup_iam_user_name must be a valid IAM user name of at most 64 characters."
  }
}

variable "iam_user_path" {
  description = "IAM path for Terraform-managed workload users. Changing the path does not rename the users or invalidate their access keys."
  type        = string
  default     = "/home-server/"
  nullable    = false

  validation {
    condition = (
      var.iam_user_path != "/" &&
      length(var.iam_user_path) <= 512 &&
      can(regex("^/[!-~]+/$", var.iam_user_path))
    )
    error_message = "iam_user_path must be a non-root IAM path that starts and ends with '/', uses only printable non-space ASCII characters, and is at most 512 characters."
  }
}

variable "backup_targets" {
  description = <<-EOT
    Postgres backup destinations, keyed by a short target name.
    Each entry creates an S3 bucket and is rendered into the backup manifest.
    include_databases defaults to every database; explicit names must exist
    when the backup runs. Prefixes are relative to the bucket root.
  EOT
  type = map(object({
    bucket                            = string
    prefix                            = optional(string, "postgres")
    retention_days                    = optional(number, 30)
    noncurrent_version_retention_days = optional(number, 7)
    include_databases                 = optional(list(string), ["*"])
    exclude_databases                 = optional(list(string), [])
  }))
  nullable = false

  validation {
    condition     = length(var.backup_targets) > 0
    error_message = "Define at least one backup target."
  }

  validation {
    condition = alltrue([
      for name in keys(var.backup_targets) :
      can(regex("^[a-z0-9][a-z0-9-]*$", name))
    ])
    error_message = "Target names are map keys and must contain only lowercase letters, digits, and hyphens."
  }

  validation {
    condition = length(distinct([
      for target in values(var.backup_targets) : target.bucket
    ])) == length(var.backup_targets)
    error_message = "Each backup target must use a different S3 bucket name."
  }

  validation {
    condition = alltrue([
      for target in values(var.backup_targets) :
      length(trimspace(target.bucket)) > 0 &&
      can(regex("^[A-Za-z0-9._/-]+$", target.prefix)) &&
      length(trim(target.prefix, "/")) > 0 &&
      target.retention_days > 0 &&
      target.noncurrent_version_retention_days > 0 &&
      length(target.include_databases) > 0 &&
      alltrue([for db in target.include_databases : length(trimspace(db)) > 0]) &&
      alltrue([for db in target.exclude_databases : length(trimspace(db)) > 0]) &&
      !contains(target.exclude_databases, "*")
    ])
    error_message = "Each target needs a bucket, a non-empty allowed prefix, positive retention periods, at least one included database, and cannot exclude '*'."
  }
}

variable "waha_media_bucket" {
  description = "S3 bucket used by n8n to archive WhatsApp media from selected groups."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.waha_media_bucket))
    error_message = "waha_media_bucket must be a valid S3 bucket name of 3 to 63 characters."
  }
}

variable "waha_media_prefix" {
  description = "S3 key prefix under which n8n stores archived WhatsApp media."
  type        = string
  default     = "waha-media"
  nullable    = false

  validation {
    condition = (
      can(regex("^[A-Za-z0-9._/-]+$", var.waha_media_prefix)) &&
      length(trim(var.waha_media_prefix, "/")) > 0
    )
    error_message = "waha_media_prefix must be a non-empty S3 key prefix containing only letters, digits, dot, underscore, hyphen, or slash."
  }
}

variable "waha_media_iam_user_name" {
  description = "IAM user used by n8n to upload WhatsApp media."
  type        = string
  default     = "waha-media-uploader"
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9+=,.@_-]{1,64}$", var.waha_media_iam_user_name))
    error_message = "waha_media_iam_user_name must be a valid IAM user name of at most 64 characters."
  }
}

variable "tags" {
  description = "Additional tags applied to taggable AWS resources."
  type        = map(string)
  default     = {}
  nullable    = false
}
