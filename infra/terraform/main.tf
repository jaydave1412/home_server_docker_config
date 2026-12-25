provider "aws" {
  region = var.aws_region

  default_tags {
    tags = merge(
      {
        ManagedBy = "terraform"
        Project   = "postgres-backup"
      },
      var.tags
    )
  }
}

locals {
  targets = {
    for name, target in var.backup_targets : name => {
      bucket                            = target.bucket
      prefix                            = trim(target.prefix, "/")
      retention_days                    = target.retention_days
      noncurrent_version_retention_days = target.noncurrent_version_retention_days
      include_databases                 = target.include_databases
      exclude_databases                 = target.exclude_databases
    }
  }

  target_names = sort(keys(local.targets))

  waha_media_prefix = trim(var.waha_media_prefix, "/")
}
