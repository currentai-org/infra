variable "env" {
  type        = string
  description = "Deployment environment name (e.g. staging, production)"
}

variable "org" {
  type        = string
  description = "Organization / project slug used in resource names"
}

variable "region" {
  type        = string
  description = "AWS region for the environment"
}

variable "oidc_provider_arn" {
  type        = string
  description = "ARN of the EKS OIDC provider"
}

variable "oidc_provider_url" {
  type        = string
  description = "URL of the EKS OIDC provider"
}

variable "rds_endpoint" {
  type        = string
  description = "Aurora PostgreSQL cluster writer endpoint"
}

variable "rds_master_username" {
  type        = string
  description = "Aurora PostgreSQL master username"
  default     = "postgres"
}

variable "rds_master_password" {
  type        = string
  description = "Aurora PostgreSQL master password"
  sensitive   = true
}

variable "redis_endpoint" {
  type        = string
  description = "ElastiCache Valkey/Redis endpoint address (nullable if disabled)"
  default     = null
}

variable "redis_port" {
  type        = number
  description = "ElastiCache Valkey/Redis port"
  default     = 6379
}

variable "agent_service_secret_name" {
  type        = string
  description = "AWS Secrets Manager secret name for agent-service (synced from Doppler)"
}

variable "pangolin_secret_name" {
  type        = string
  description = "AWS Secrets Manager secret name for pangolin (synced from Doppler)"
}

variable "infra_secret_name" {
  type        = string
  description = "AWS Secrets Manager secret name for shared infra secrets (Grafana, Prometheus, Argo CD admin and notifications, synced from Doppler)"
}

variable "additional_secret_names" {
  type        = list(string)
  description = "Additional AWS Secrets Manager secret names ESO may read (matched by ARN prefix so secrets can be populated after terraform apply)"
  default     = []
}
