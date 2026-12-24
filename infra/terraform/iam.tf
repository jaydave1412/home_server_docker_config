resource "aws_iam_user" "backup" {
  name = var.backup_iam_user_name
}

data "aws_iam_policy_document" "backup" {
  statement {
    sid    = "UploadBackupsAndMultipartParts"
    effect = "Allow"
    actions = [
      "s3:AbortMultipartUpload",
      "s3:ListMultipartUploadParts",
      "s3:PutObject",
    ]
    resources = [
      for name in local.target_names :
      "${aws_s3_bucket.backup[name].arn}/${local.targets[name].prefix}/*"
    ]
  }

  statement {
    sid       = "ListIncompleteMultipartUploads"
    effect    = "Allow"
    actions   = ["s3:ListBucketMultipartUploads"]
    resources = [for name in local.target_names : aws_s3_bucket.backup[name].arn]
  }
}

resource "aws_iam_user_policy" "backup" {
  name   = "postgres-backup-s3"
  user   = aws_iam_user.backup.name
  policy = data.aws_iam_policy_document.backup.json
}
