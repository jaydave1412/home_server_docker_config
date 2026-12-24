output "backup_buckets" {
  description = "Terraform-managed backup buckets, keyed by target name."
  value = {
    for name in local.target_names : name => aws_s3_bucket.backup[name].bucket
  }
}

output "backup_iam_user_name" {
  description = "IAM user for the backup container. Create its access key with the AWS CLI."
  value       = aws_iam_user.backup.name
}

output "backup_targets_manifest" {
  description = "Generated manifest consumed by postgres-backup. Commit it after apply."
  value       = local_file.backup_targets.filename
}
