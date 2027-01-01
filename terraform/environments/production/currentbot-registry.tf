# The registry for Currentbot's image, and the role its build signs in to AWS with to copy a signed image here. The
# cluster's nodes already pull from this account's registries.

# The registry was made before this file, so it is taken over and not made again. Drop this block after the first apply.
import {
  to = aws_ecr_repository.currentbot
  id = "currentbot"
}

resource "aws_ecr_repository" "currentbot" {
  name = "currentbot"
  # Deployments pin a digest, so a tag only helps a person find a build.
  image_tag_mutability = "MUTABLE"
  # A setting made by hand that differs from these must stop the plan, never replace the registry.
  lifecycle {
    prevent_destroy = true
  }
}

locals {
  # The ids of the organization and the repository are part of the name, as in tafereel-connector-registry.tf.
  currentbot_image_builds = "repo:currentai-org@254558215/currentbot@1478099097:ref:refs/heads/main"
}

resource "aws_iam_role" "currentbot_push" {
  name = "${var.env}-currentbot-push"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = data.aws_iam_openid_connect_provider.github.arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = local.currentbot_image_builds
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "currentbot_push" {
  name = "${var.env}-currentbot-push"
  role = aws_iam_role.currentbot_push.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # Supports no resource ARN. What the token may do is limited by the statement below.
        Sid      = "SignInToTheRegistry"
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        # Reading back is for comparing the copy's digest with the signed one. Nothing may be deleted.
        Sid    = "PushAndReadBack"
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:BatchGetImage",
          "ecr:CompleteLayerUpload",
          "ecr:GetDownloadUrlForLayer",
          "ecr:InitiateLayerUpload",
          "ecr:PutImage",
          "ecr:UploadLayerPart",
        ]
        Resource = aws_ecr_repository.currentbot.arn
      },
    ]
  })
}

output "currentbot_push_role" {
  description = "ARN of the role Currentbot's build signs in to AWS with"
  value       = aws_iam_role.currentbot_push.arn
}
