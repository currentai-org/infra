variable "env" {
  type        = string
  description = "Environment name (e.g. staging, prod)"
}

variable "org" {
  type        = string
  description = "Organization / project slug"
}

variable "vpc_id" {
  type        = string
  description = "Local EKS VPC ID"
}

variable "private_route_table_ids" {
  type        = list(string)
  description = "Private route table IDs in the EKS VPC where routes to the E2B VPC are added"
}

variable "e2b_account_id" {
  type        = string
  description = "12-digit AWS account ID holding the E2B sandbox VPC"
  validation {
    condition     = can(regex("^[0-9]{12}$", var.e2b_account_id))
    error_message = "e2b_account_id must be a 12-digit AWS account ID."
  }
}

variable "e2b_region" {
  type        = string
  description = "AWS region of the E2B sandbox VPC (e.g. eu-central-1)"
  default     = "eu-central-1"
}

variable "e2b_vpc_id" {
  type        = string
  description = "VPC ID of the E2B sandbox stack (vpc-...)"
  validation {
    condition     = can(regex("^vpc-[0-9a-f]+$", var.e2b_vpc_id))
    error_message = "e2b_vpc_id must be a valid VPC ID (vpc-...)."
  }
}

variable "e2b_vpc_cidr" {
  type        = string
  description = "IPv4 CIDR block of the E2B sandbox VPC (default 10.10.0.0/16)"
  default     = "10.10.0.0/16"
}

variable "peering_accepted" {
  type        = bool
  description = "Set to true after the E2B account accepts the peering connection so requester remote DNS resolution can be enabled"
  default     = false
}
