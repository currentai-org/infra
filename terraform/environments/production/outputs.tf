output "vpc_id" {
  description = "VPC ID"
  value       = module.vpc.vpc_id
}

output "vpc_cidr_block" {
  description = "VPC IPv4 CIDR block (pass as peer_vpc_cidr to E2B)"
  value       = module.vpc.vpc_cidr_block
}

output "e2b_peering_connection_id" {
  description = "Cross-account/inter-region VPC peering connection ID to pass to E2B, or null when peering is disabled"
  value       = length(module.e2b_peering) > 0 ? module.e2b_peering[0].peering_connection_id : null
}

output "eks_cluster_name" {
  description = "EKS cluster name"
  value       = module.eks.cluster_name
}

output "eks_cluster_endpoint" {
  description = "EKS cluster API endpoint"
  value       = module.eks.cluster_endpoint
}

output "rds_cluster_endpoint" {
  description = "Aurora PostgreSQL writer endpoint"
  value       = module.rds.cluster_endpoint
}

output "redis_serverless_endpoint" {
  description = "ElastiCache Serverless Valkey endpoint"
  value       = module.redis.serverless_endpoint
}

output "external_secrets_irsa_role_arn" {
  description = "IAM Role ARN for External Secrets Operator IRSA"
  value       = module.secrets_iam.external_secrets_irsa_role_arn
}

output "storage_backup_bucket_name" {
  description = "Write-once S3 bucket holding production custodial storage snapshots"
  value       = module.storage_backup.backup_bucket_name
}

output "storage_backup_irsa_role_arn" {
  description = "IAM Role ARN for the storage-backup Kubernetes ServiceAccount"
  value       = module.storage_backup.irsa_role_arn
}
