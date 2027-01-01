# A daily snapshot, kept 7 days, of the tracker connector's /data volume. EKS Auto Mode automatically tags dynamically
# provisioned PVC volumes with kubernetes.io/created-for/pvc/namespace = currentai-tafereel-connector, so backups activate
# automatically on first deploy without manual tagging or widening the EKS cluster role. The explicit
# tafereel-connector-backup = daily tag is also matched (DLM target_tags uses OR logic) so manually restored volumes are
# covered as well.
#
# The volume holds each person's signing key, so a snapshot is secret material. Without one, a lost disk hides everything
# that was written through the connector.
#
# To restore: make a gp3 volume from the snapshot and tag it eks:eks-cluster-name = <the cluster's name>, without which EKS
# Auto Mode can't attach it, and tafereel-connector-backup = daily. Then add a PersistentVolume (driver
# ebs.csi.eks.amazonaws.com, the volume's id and zone) with a claim bound to it, and name the claim in
# persistence.existingClaim.

data "aws_caller_identity" "current" {}

locals {
  tafereel_connector_backup_tag        = "tafereel-connector-backup"
  tafereel_connector_pvc_namespace_tag = "kubernetes.io/created-for/pvc/namespace"
  tafereel_connector_pvc_namespace     = "currentai-tafereel-connector"
  tafereel_connector_volumes           = "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:volume/*"
  # Snapshot ARNs carry no account id.
  tafereel_connector_snapshots = "arn:aws:ec2:${var.region}::snapshot/*"
}

resource "aws_iam_role" "tafereel_connector_backup" {
  name = "${var.env}-tafereel-connector-backup"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "dlm.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy" "tafereel_connector_backup" {
  name = "${var.env}-tafereel-connector-backup"
  role = aws_iam_role.tafereel_connector_backup.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # EC2's Describe actions support no resource ARN or tag condition.
        Sid      = "DescribeOnly"
        Effect   = "Allow"
        Action   = ["ec2:DescribeVolumes", "ec2:DescribeInstances", "ec2:DescribeSnapshots"]
        Resource = "*"
      },
      {
        Sid       = "SnapshotTaggedVolumes"
        Effect    = "Allow"
        Action    = "ec2:CreateSnapshot"
        Resource  = local.tafereel_connector_volumes
        Condition = { StringEquals = { "aws:ResourceTag/${local.tafereel_connector_backup_tag}" = "daily" } }
      },
      {
        Sid      = "SnapshotPvcVolumes"
        Effect   = "Allow"
        Action   = "ec2:CreateSnapshot"
        Resource = local.tafereel_connector_volumes
        Condition = {
          StringEquals = {
            "aws:ResourceTag/eks:eks-cluster-name"                          = module.eks.cluster_name
            "aws:ResourceTag/${local.tafereel_connector_pvc_namespace_tag}" = local.tafereel_connector_pvc_namespace
          }
        }
      },
      {
        # CreateSnapshot needs the new snapshot as well, which has no tag yet. The statement above limits the volume.
        Sid      = "TheNewSnapshot"
        Effect   = "Allow"
        Action   = "ec2:CreateSnapshot"
        Resource = local.tafereel_connector_snapshots
      },
      {
        # Only while creating one, so this role can't tag another snapshot and then delete it.
        Sid       = "TagSnapshotsOnCreate"
        Effect    = "Allow"
        Action    = "ec2:CreateTags"
        Resource  = local.tafereel_connector_snapshots
        Condition = { StringEquals = { "ec2:CreateAction" = ["CreateSnapshot", "CreateSnapshots"] } }
      },
      {
        Sid       = "DeleteOwnSnapshots"
        Effect    = "Allow"
        Action    = "ec2:DeleteSnapshot"
        Resource  = local.tafereel_connector_snapshots
        Condition = { StringEquals = { "aws:ResourceTag/${local.tafereel_connector_backup_tag}" = "data" } }
      },
    ]
  })
}

resource "aws_dlm_lifecycle_policy" "tafereel_connector" {
  description        = "Tracker connector volume daily kept 7 days"
  execution_role_arn = aws_iam_role.tafereel_connector_backup.arn
  state              = "ENABLED"
  depends_on         = [aws_iam_role_policy.tafereel_connector_backup]

  policy_details {
    resource_types = ["VOLUME"]
    target_tags = {
      (local.tafereel_connector_backup_tag)        = "daily"
      (local.tafereel_connector_pvc_namespace_tag) = local.tafereel_connector_pvc_namespace
    }

    schedule {
      name      = "daily"
      copy_tags = false
      create_rule {
        interval      = 24
        interval_unit = "HOURS"
        times         = ["03:00"]
      }
      retain_rule {
        interval      = 7
        interval_unit = "DAYS"
      }
      tags_to_add = { (local.tafereel_connector_backup_tag) = "data" }
    }
  }
}
