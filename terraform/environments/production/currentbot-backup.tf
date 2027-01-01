# A daily snapshot, kept 7 days, of Currentbot's /data volume (ledger.json, done-notices.json, local SQLite/JSON state).
# EKS Auto Mode automatically tags dynamically provisioned PVC volumes with
# kubernetes.io/created-for/pvc/namespace = currentai-currentbot, so backups activate automatically without manual
# tagging or widening the EKS cluster role. The explicit currentbot-backup = daily tag is also matched (DLM target_tags
# uses OR logic) so manually restored volumes are covered as well.
#
# To restore: make a gp3 volume from the snapshot and tag it eks:eks-cluster-name = <the cluster's name>, without which
# EKS Auto Mode can't attach it, and currentbot-backup = daily. Then add a PersistentVolume (driver
# ebs.csi.eks.amazonaws.com, the volume's id and zone) with a claim bound to it, and name the claim in
# persistence.existingClaim.

locals {
  currentbot_backup_tag        = "currentbot-backup"
  currentbot_pvc_namespace_tag = "kubernetes.io/created-for/pvc/namespace"
  currentbot_pvc_namespace     = "currentai-currentbot"
  currentbot_volumes           = "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:volume/*"
  # Snapshot ARNs carry no account id.
  currentbot_snapshots = "arn:aws:ec2:${var.region}::snapshot/*"
}

resource "aws_iam_role" "currentbot_backup" {
  name = "${var.env}-currentbot-backup"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "dlm.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy" "currentbot_backup" {
  name = "${var.env}-currentbot-backup"
  role = aws_iam_role.currentbot_backup.name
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
        Resource  = local.currentbot_volumes
        Condition = { StringEquals = { "aws:ResourceTag/${local.currentbot_backup_tag}" = "daily" } }
      },
      {
        Sid      = "SnapshotPvcVolumes"
        Effect   = "Allow"
        Action   = "ec2:CreateSnapshot"
        Resource = local.currentbot_volumes
        Condition = {
          StringEquals = {
            "aws:ResourceTag/eks:eks-cluster-name"                  = module.eks.cluster_name
            "aws:ResourceTag/${local.currentbot_pvc_namespace_tag}" = local.currentbot_pvc_namespace
          }
        }
      },
      {
        # CreateSnapshot needs the new snapshot as well, which has no tag yet. The statement above limits the volume.
        Sid      = "TheNewSnapshot"
        Effect   = "Allow"
        Action   = "ec2:CreateSnapshot"
        Resource = local.currentbot_snapshots
      },
      {
        # Only while creating one, so this role can't tag another snapshot and then delete it.
        Sid       = "TagSnapshotsOnCreate"
        Effect    = "Allow"
        Action    = "ec2:CreateTags"
        Resource  = local.currentbot_snapshots
        Condition = { StringEquals = { "ec2:CreateAction" = ["CreateSnapshot", "CreateSnapshots"] } }
      },
      {
        Sid       = "DeleteOwnSnapshots"
        Effect    = "Allow"
        Action    = "ec2:DeleteSnapshot"
        Resource  = local.currentbot_snapshots
        Condition = { StringEquals = { "aws:ResourceTag/${local.currentbot_backup_tag}" = "data" } }
      },
    ]
  })
}

resource "aws_dlm_lifecycle_policy" "currentbot" {
  description        = "Currentbot data volume daily kept 7 days"
  execution_role_arn = aws_iam_role.currentbot_backup.arn
  state              = "ENABLED"
  depends_on         = [aws_iam_role_policy.currentbot_backup]

  policy_details {
    resource_types = ["VOLUME"]
    target_tags = {
      (local.currentbot_backup_tag)        = "daily"
      (local.currentbot_pvc_namespace_tag) = local.currentbot_pvc_namespace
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
      tags_to_add = { (local.currentbot_backup_tag) = "data" }
    }
  }
}
