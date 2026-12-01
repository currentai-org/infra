# Cross-account / inter-region VPC peering requester from an EKS VPC to the dedicated E2B sandbox account.
#
# AWS forbids auto_accept = true on cross-account or inter-region peering, and forbids modifying
# aws_vpc_peering_connection_options until the peering is active. Bootstrap in two steps:
#   1. Apply here with peering_accepted = false -> copy output e2b_peering_connection_id (pcx-...).
#   2. Accept on the E2B side (alpha's e2b-infra-deploy.yml with peer_connection_id + peer_vpc_cidr).
#   3. Flip peering_accepted = true here and apply to enable requester remote DNS resolution.

resource "aws_vpc_peering_connection" "this" {
  vpc_id        = var.vpc_id
  peer_owner_id = var.e2b_account_id
  peer_vpc_id   = var.e2b_vpc_id
  peer_region   = var.e2b_region
  auto_accept   = false

  tags = {
    Name        = "${var.env}-${var.org}-to-e2b"
    Environment = var.env
  }
}

resource "aws_vpc_peering_connection_options" "this" {
  count                     = var.peering_accepted ? 1 : 0
  vpc_peering_connection_id = aws_vpc_peering_connection.this.id

  requester {
    allow_remote_vpc_dns_resolution = true
  }
}

resource "aws_route" "to_e2b" {
  count                     = length(var.private_route_table_ids)
  route_table_id            = var.private_route_table_ids[count.index]
  destination_cidr_block    = var.e2b_vpc_cidr
  vpc_peering_connection_id = aws_vpc_peering_connection.this.id
}
