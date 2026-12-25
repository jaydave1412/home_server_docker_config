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

output "waha_media_bucket" {
  description = "S3 bucket used by n8n to archive WhatsApp media."
  value       = aws_s3_bucket.waha_media.bucket
}

output "waha_media_prefix" {
  description = "S3 key prefix used for archived WhatsApp media."
  value       = local.waha_media_prefix
}

output "waha_media_iam_user_name" {
  description = "IAM user used by n8n to upload archived WhatsApp media."
  value       = aws_iam_user.waha_media.name
}
