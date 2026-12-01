# Nightly custodial storage backup bucket + EKS IRSA write-only role (production only).
# Preserves the exact bucket naming, retention policy, and write-once guarantees of the retired
# storage-backup/deploy/aws/ stack without running a 24/7 EC2 host.

data "aws_caller_identity" "current" {}

locals {
  bucket_name      = "${var.bucket_prefix}-${data.aws_caller_identity.current.account_id}"
  oidc_issuer_host = replace(var.oidc_provider_url, "https://", "")
}

resource "aws_s3_bucket" "backup" {
  bucket              = local.bucket_name
  object_lock_enabled = var.object_lock_days > 0

  lifecycle {
    prevent_destroy = true # the only copy of people's files outside the primary store
  }

  tags = {
    Name        = local.bucket_name
    Environment = var.env
    Project     = "storage-backup"
  }
}

resource "aws_s3_bucket_object_lock_configuration" "backup" {
  count      = var.object_lock_days > 0 ? 1 : 0
  bucket     = aws_s3_bucket.backup.id
  depends_on = [aws_s3_bucket_versioning.backup]

  rule {
    default_retention {
      mode = "GOVERNANCE"
      days = var.object_lock_days
    }
  }
}

resource "aws_s3_bucket_public_access_block" "backup" {
  bucket                  = aws_s3_bucket.backup.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "backup" {
  bucket = aws_s3_bucket.backup.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "backup" {
  bucket = aws_s3_bucket.backup.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "backup" {
  bucket = aws_s3_bucket.backup.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "backup" {
  bucket     = aws_s3_bucket.backup.id
  depends_on = [aws_s3_bucket_versioning.backup]

  rule {
    id     = "expire-snapshots"
    status = "Enabled"
    filter {}

    expiration {
      days = var.retention_days
    }

    noncurrent_version_expiration {
      noncurrent_days = 7
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }

  rule {
    id     = "clean-delete-markers"
    status = "Enabled"
    filter {}

    expiration {
      expired_object_delete_marker = true
    }
  }
}

resource "aws_s3_bucket_policy" "backup" {
  bucket     = aws_s3_bucket.backup.id
  depends_on = [aws_s3_bucket_public_access_block.backup]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "TlsOnly"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.backup.arn, "${aws_s3_bucket.backup.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
      {
        Sid       = "SnapshotsAreWriteOnce"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.backup.arn}/snapshots/*"
        Condition = { Null = { "s3:if-none-match" = "true" } }
      }
    ]
  })
}

# Write-only EKS IRSA role for the storage-backup CronJob: PutObject under snapshots/* only (no list, get, or delete).
resource "aws_iam_role" "irsa" {
  name        = "${var.env}-${var.org}-storage-backup-irsa"
  description = "Write-only PutObject access to the custodial storage backup bucket for the EKS CronJob"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = var.oidc_provider_arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "${local.oidc_issuer_host}:sub" = "system:serviceaccount:${var.namespace}:${var.service_account_name}"
            "${local.oidc_issuer_host}:aud" = "sts.amazonaws.com"
          }
        }
      }
    ]
  })

  tags = {
    Name        = "${var.env}-${var.org}-storage-backup-irsa"
    Environment = var.env
    Project     = "storage-backup"
  }
}

resource "aws_iam_role_policy" "put_snapshots" {
  name = "put-snapshots-only"
  role = aws_iam_role.irsa.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "WriteOnlySnapshots"
        Effect   = "Allow"
        Action   = ["s3:PutObject"]
        Resource = "${aws_s3_bucket.backup.arn}/snapshots/*"
      }
    ]
  })
}
