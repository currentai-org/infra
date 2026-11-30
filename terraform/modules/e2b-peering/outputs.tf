output "peering_connection_id" {
  description = "VPC peering connection ID (pcx-...) to pass to the E2B accepter stack"
  value       = aws_vpc_peering_connection.this.id
}

output "e2b_vpc_cidr" {
  description = "Routed E2B VPC CIDR block"
  value       = var.e2b_vpc_cidr
}

output "peering_accepted" {
  description = "Whether requester remote DNS resolution is enabled"
  value       = var.peering_accepted
}
