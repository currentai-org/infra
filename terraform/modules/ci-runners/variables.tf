variable "env" {
  type        = string
  description = "Environment name (staging)"
}

variable "org" {
  type        = string
  description = "Organization / project slug"
}

variable "artifact_retention_days" {
  type        = number
  description = "Days GitHub Actions CI artifacts are retained in S3 before automatic expiration"
  default     = 14
}

variable "oidc_provider_arn" {
  type        = string
  description = "ARN of the EKS IAM OIDC provider"
}

variable "oidc_provider_url" {
  type        = string
  description = "URL of the EKS IAM OIDC provider"
}

variable "namespace" {
  type        = string
  description = "Kubernetes namespace running ARC runner pods"
  default     = "arc-runners"
}

variable "service_account_name" {
  type        = string
  description = "Kubernetes ServiceAccount name attached to ARC runner pods"
  default     = "arc-runner"
}
