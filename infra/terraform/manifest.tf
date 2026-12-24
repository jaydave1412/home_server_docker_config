resource "local_file" "backup_targets" {
  # This is deliberately in the runtime checkout: Compose bind-mounts this
  # directory read-only into postgres-backup. It contains no credentials.
  filename = "${path.module}/../postgres-backup/generated/targets.json"

  content = "${jsonencode({
    version     = 1
    generatedBy = "infra/terraform - do not edit by hand"
    targets = [
      for name in local.target_names : {
        name             = name
        bucket           = local.targets[name].bucket
        region           = var.aws_region
        prefix           = local.targets[name].prefix
        includeDatabases = local.targets[name].include_databases
        excludeDatabases = local.targets[name].exclude_databases
      }
    ]
  })}\n"

  file_permission = "0644"

  # Do not publish a manifest that references buckets or a policy that are not
  # in place. This also makes the file part of the Terraform dependency graph.
  depends_on = [
    aws_s3_bucket.backup,
    aws_iam_user_policy.backup,
  ]
}
