variable "env" {
  type        = string
  description = "Environment name (e.g. prod)"
}

variable "org" {
  type        = string
  description = "Organization / project slug"
}

variable "bucket_prefix" {
  type        = string
  description = "Prefix for the backup S3 bucket (<bucket_prefix>-<account_id>); preserves existing naming"
  default     = "potluck-storage-backup-production"
}

variable "retention_days" {
  type        = number
  description = "Days snapshots are retained before automatic expiration"
  default     = 30
}

variable "object_lock_days" {
  type        = number
  description = "Days S3 Object Lock holds snapshot versions in governance mode (0 = off; must be chosen at bucket creation)"
  default     = 0
  validation {
    condition     = var.object_lock_days >= 0 && var.object_lock_days <= var.retention_days && floor(var.object_lock_days) == var.object_lock_days
    error_message = "object_lock_days must be a whole number from 0 to retention_days."
  }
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
  description = "Kubernetes namespace running the storage-backup CronJob"
  default     = "storage-backup"
}

variable "service_account_name" {
  type        = string
  description = "Kubernetes ServiceAccount name used by the storage-backup CronJob"
  default     = "storage-backup"
}
