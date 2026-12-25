resource "aws_s3_bucket" "backup" {
  for_each = local.targets
  bucket   = each.value.bucket

  tags = {
    BackupTarget = each.key
  }

  lifecycle {
    # Removing a target from configuration must not silently delete backups.
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_public_access_block" "backup" {
  for_each = local.targets
  bucket   = aws_s3_bucket.backup[each.key].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "backup" {
  for_each = local.targets
  bucket   = aws_s3_bucket.backup[each.key].id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "backup" {
  for_each = local.targets
  bucket   = aws_s3_bucket.backup[each.key].id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "backup" {
  for_each = local.targets
  bucket   = aws_s3_bucket.backup[each.key].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "backup" {
  for_each = local.targets
  bucket   = aws_s3_bucket.backup[each.key].id

  rule {
    id     = "retain-backups"
    status = "Enabled"

    filter {
      prefix = "${each.value.prefix}/"
    }

    expiration {
      days = each.value.retention_days
    }

    noncurrent_version_expiration {
      noncurrent_days = each.value.noncurrent_version_retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }

  depends_on = [aws_s3_bucket_versioning.backup]
}

resource "aws_s3_bucket_policy" "backup_tls_only" {
  for_each = local.targets
  bucket   = aws_s3_bucket.backup[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.backup[each.key].arn,
          "${aws_s3_bucket.backup[each.key].arn}/*",
        ]
        Condition = {
          Bool = {
            "aws:SecureTransport" = "false"
          }
        }
      }
    ]
  })

  depends_on = [aws_s3_bucket_public_access_block.backup]
}

resource "aws_s3_bucket" "waha_media" {
  bucket = var.waha_media_bucket

  tags = {
    Project = "waha-media"
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_public_access_block" "waha_media" {
  bucket = aws_s3_bucket.waha_media.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "waha_media" {
  bucket = aws_s3_bucket.waha_media.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "waha_media" {
  bucket = aws_s3_bucket.waha_media.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "waha_media" {
  bucket = aws_s3_bucket.waha_media.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "waha_media" {
  bucket = aws_s3_bucket.waha_media.id

  rule {
    id     = "retain-media-versions"
    status = "Enabled"

    filter {
      prefix = "${local.waha_media_prefix}/"
    }

    noncurrent_version_expiration {
      noncurrent_days = 30
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }

  depends_on = [aws_s3_bucket_versioning.waha_media]
}

resource "aws_s3_bucket_policy" "waha_media_tls_only" {
  bucket = aws_s3_bucket.waha_media.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.waha_media.arn,
          "${aws_s3_bucket.waha_media.arn}/*",
        ]
        Condition = {
          Bool = {
            "aws:SecureTransport" = "false"
          }
        }
      }
    ]
  })

  depends_on = [aws_s3_bucket_public_access_block.waha_media]
}
