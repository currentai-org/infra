# S3 CI artifact bucket + least-privilege EKS IRSA role for GitHub Actions Runner Controller (ARC)
# pods running on the staging EKS cluster.

data "aws_caller_identity" "current" {}

locals {
  bucket_name      = "${var.env}-${var.org}-ci-artifacts-${data.aws_caller_identity.current.account_id}"
  oidc_issuer_host = replace(var.oidc_provider_url, "https://", "")
}

resource "aws_s3_bucket" "artifacts" {
  bucket = local.bucket_name

  tags = {
    Name        = local.bucket_name
    Environment = var.env
    Project     = "ci-runners"
  }
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket                  = aws_s3_bucket.artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id

  rule {
    id     = "expire-ci-artifacts"
    status = "Enabled"
    filter {}

    expiration {
      days = var.artifact_retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

resource "aws_s3_bucket_policy" "artifacts" {
  bucket     = aws_s3_bucket.artifacts.id
  depends_on = [aws_s3_bucket_public_access_block.artifacts]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "TlsOnly"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.artifacts.arn, "${aws_s3_bucket.artifacts.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      }
    ]
  })
}

# Scoped EKS IRSA role for ARC runner pods: access to the CI artifact bucket ONLY.
resource "aws_iam_role" "runner_irsa" {
  name        = "${var.env}-${var.org}-arc-runner-irsa"
  description = "Allows ARC GitHub Actions runner pods to read and write CI artifacts in S3 only"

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
    Name        = "${var.env}-${var.org}-arc-runner-irsa"
    Environment = var.env
    Project     = "ci-runners"
  }
}

resource "aws_iam_role_policy" "artifacts_access" {
  name = "ci-artifacts-s3-access"
  role = aws_iam_role.runner_irsa.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ListArtifactsBucket"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = aws_s3_bucket.artifacts.arn
      },
      {
        Sid    = "ReadWriteArtifactsObjects"
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject"
        ]
        Resource = "${aws_s3_bucket.artifacts.arn}/*"
      }
    ]
  })
}
