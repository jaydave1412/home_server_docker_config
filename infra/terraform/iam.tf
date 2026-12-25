resource "aws_iam_user" "backup" {
  name = var.backup_iam_user_name
  path = var.iam_user_path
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

resource "aws_iam_user" "waha_media" {
  name = var.waha_media_iam_user_name
  path = var.iam_user_path

  tags = {
    Project = "waha-media"
  }
}

data "aws_iam_policy_document" "waha_media" {
  statement {
    sid    = "UploadWahaMedia"
    effect = "Allow"
    actions = [
      "s3:AbortMultipartUpload",
      "s3:ListMultipartUploadParts",
      "s3:PutObject",
    ]
    resources = [
      "${aws_s3_bucket.waha_media.arn}/${local.waha_media_prefix}/*",
    ]
  }

  statement {
    sid       = "ReadWahaMediaBucketLocation"
    effect    = "Allow"
    actions   = ["s3:GetBucketLocation"]
    resources = [aws_s3_bucket.waha_media.arn]
  }
}

resource "aws_iam_user_policy" "waha_media" {
  name   = "waha-media-s3"
  user   = aws_iam_user.waha_media.name
  policy = data.aws_iam_policy_document.waha_media.json
}
