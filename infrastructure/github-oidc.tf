# ==============================================================================
# GitHub OIDC -> AWS IAM  (keyless CI)
# ==============================================================================
# Two roles, both assumable ONLY by GitHub Actions of YOUR repo and ONLY from the
# main branch (or from the "infra" GitHub Environment for terraform apply):
#
#   github_ecr        release-pipeline.yml   push images to ECR (nothing else)
#   github_terraform  infrastructure-pipeline.yml   plan / apply the infrastructure
#
# Why two roles: the pipeline that builds images runs on every push, so it only
# gets the permissions it needs (push to our 13 ECR repos). The much more powerful
# Terraform role is only reachable from main or from the approval-gated
# Environment, never from a pull-request branch.
#
# The Terraform role is still very powerful (PowerUserAccess + iam:*, i.e. close to
# admin) because Terraform must create IAM roles for IRSA. That is acceptable for a
# dev/demo account; in production you would scope it down further.
# ==============================================================================

data "aws_caller_identity" "current" {}

# The GitHub Actions OIDC identity provider (the cluster has its own separate
# one). AWS ignores the thumbprint for GitHub's provider since 2023, but we pass
# the known root thumbprint for explicitness.
# NOTE: an account can only have ONE provider for this URL. If you already created
# it before, import it instead:  terraform import aws_iam_openid_connect_provider.github <arn>
resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b84397ab8103646fd6"]

  tags = { Name = "${var.project_name}-github-oidc" }
}

locals {
  # main branch only (push events, workflow_dispatch started from main)
  github_subjects_main = ["repo:${var.github_org_repo}:ref:refs/heads/main"]

  # a job that declares `environment: <name>` gets this subject INSTEAD of the ref one
  github_subjects_infra = concat(
    local.github_subjects_main,
    ["repo:${var.github_org_repo}:environment:${var.github_infra_environment}"],
  )
}

# ----------------------------------------------------------------- ECR push ---
resource "aws_iam_role" "github_ecr" {
  name = "${var.project_name}-github-ecr"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Federated = aws_iam_openid_connect_provider.github.arn
      }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = local.github_subjects_main
        }
      }
    }]
  })

  tags = { Name = "${var.project_name}-github-ecr" }
}

resource "aws_iam_role_policy" "github_ecr" {
  name = "ecr-push"
  role = aws_iam_role.github_ecr.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:BatchGetImage",
          "ecr:CompleteLayerUpload",
          "ecr:DescribeImages",
          "ecr:GetDownloadUrlForLayer",
          "ecr:InitiateLayerUpload",
          "ecr:PutImage",
          "ecr:UploadLayerPart",
        ]
        Resource = values(module.ecr.repository_arns)
      },
    ]
  })
}

# ------------------------------------------------------------------ Terraform -
resource "aws_iam_role" "github_terraform" {
  name = "${var.project_name}-github-terraform"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Federated = aws_iam_openid_connect_provider.github.arn
      }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = local.github_subjects_infra
        }
      }
    }]
  })

  tags = { Name = "${var.project_name}-github-terraform" }
}

# Managed: PowerUserAccess - create/manage AWS resources, but not IAM.
resource "aws_iam_role_policy_attachment" "github_terraform_poweruser" {
  role       = aws_iam_role.github_terraform.id
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

# Inline: IAM management so Terraform can build the IRSA roles/policies.
resource "aws_iam_role_policy" "github_terraform_iam" {
  name = "iam-management"
  role = aws_iam_role.github_terraform.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "iam:*"
      Resource = "*"
    }]
  })
}
