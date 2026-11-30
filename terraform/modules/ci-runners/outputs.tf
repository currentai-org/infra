output "artifact_bucket_name" {
  description = "Name of the S3 bucket storing GitHub Actions CI artifacts"
  value       = aws_s3_bucket.artifacts.id
}

output "artifact_bucket_arn" {
  description = "ARN of the S3 bucket storing GitHub Actions CI artifacts"
  value       = aws_s3_bucket.artifacts.arn
}

output "runner_irsa_role_arn" {
  description = "IAM Role ARN annotated on the arc-runner Kubernetes ServiceAccount"
  value       = aws_iam_role.runner_irsa.arn
}
