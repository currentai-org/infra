# The registry for the tracker connector's image, and the role its build signs in to AWS with. The cluster's nodes already
# pull from this account's registries.

resource "aws_ecr_repository" "tafereel_connector" {
  name = "tafereel-connector"
  # Deployments pin a digest, so a tag only helps a person find a build.
  image_tag_mutability = "MUTABLE"
}

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

locals {
  # The numbers are the ids of the organization and the repository, which GitHub puts in the name for repositories made
  # after 15 July 2026. A new repository under the old name is refused.
  tafereel_connector_image_builds = "repo:currentai-org@254558215/tafereel-image@1520015723:ref:refs/heads/main"
}

resource "aws_iam_role" "tafereel_connector_push" {
  name = "${var.env}-tafereel-connector-push"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = data.aws_iam_openid_connect_provider.github.arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = local.tafereel_connector_image_builds
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "tafereel_connector_push" {
  name = "${var.env}-tafereel-connector-push"
  role = aws_iam_role.tafereel_connector_push.name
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
        # Reading back is for checking the signature after the push. Nothing may be deleted.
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
        Resource = aws_ecr_repository.tafereel_connector.arn
      },
    ]
  })
}

output "tafereel_connector_push_role" {
  description = "ARN of the role the image's build signs in to AWS with"
  value       = aws_iam_role.tafereel_connector_push.arn
}
