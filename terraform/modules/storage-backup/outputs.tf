output "backup_bucket_name" {
  description = "Name of the write-once custodial storage backup S3 bucket"
  value       = aws_s3_bucket.backup.id
}

output "backup_bucket_arn" {
  description = "ARN of the write-once custodial storage backup S3 bucket"
  value       = aws_s3_bucket.backup.arn
}

output "irsa_role_arn" {
  description = "IAM Role ARN annotated on the storage-backup Kubernetes ServiceAccount"
  value       = aws_iam_role.irsa.arn
}
