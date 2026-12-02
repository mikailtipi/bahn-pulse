# GitHub Actions -> AWS without stored keys (OIDC). Lives in the bootstrap stack, which is only
# applied by hand: the CI roles can never change their own trust or permissions.
#
#   bahn-pulse-gha-plan    pull requests of this repository: read-only, `terraform plan -lock=false`
#   bahn-pulse-gha-deploy  only the `production` GitHub environment (main + required reviewer):
#                          builds and applies the live stack
#
# Fork pull requests get no OIDC token from GitHub, so only branches of this repository can
# assume the plan role.

locals {
  # GitHub's immutable subject (owner and repository ids): a renamed or re-created repository
  # with the same name cannot assume the roles. `gh api repos/<repo>/actions/oidc/customization/sub`
  github_subject = "repo:mikailtipi@51881406/bahn-pulse@1470382111"
  oidc_host      = "token.actions.githubusercontent.com"
  state_bucket   = module.state_bucket.id
}

data "aws_caller_identity" "current" {}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://${local.oidc_host}"
  client_id_list = ["sts.amazonaws.com"]
  # AWS validates GitHub's certificate itself; the thumbprint is required by the API only.
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"]
}

data "aws_iam_policy_document" "trust_plan" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["${local.github_subject}:pull_request"]
    }
  }
}

data "aws_iam_policy_document" "trust_deploy" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["${local.github_subject}:environment:production"]
    }
  }
}

# ------------------------------------------------------------------------------ plan (read-only)

resource "aws_iam_role" "gha_plan" {
  name                 = "bahn-pulse-gha-plan"
  description          = "GitHub Actions: terraform plan on pull requests (read-only)."
  assume_role_policy   = data.aws_iam_policy_document.trust_plan.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "gha_plan_readonly" {
  role       = aws_iam_role.gha_plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

# ReadOnlyAccess can read every object and parameter; the plan role needs state only. Bronze
# and lakehouse data and the DB API keys stay out of reach of pull request code.
resource "aws_iam_role_policy" "gha_plan_limits" {
  name = "data-objects-denied"
  role = aws_iam_role.gha_plan.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid         = "OnlyStateObjects"
        Effect      = "Deny"
        Action      = ["s3:GetObject", "s3:GetObjectVersion"]
        NotResource = ["arn:aws:s3:::${local.state_bucket}/*"]
      },
      {
        Sid      = "NoSecrets"
        Effect   = "Deny"
        Action   = ["ssm:GetParameter*", "secretsmanager:GetSecretValue", "kms:Decrypt"]
        Resource = "*"
      },
    ]
  })
}

# ------------------------------------------------------------------------------ deploy

resource "aws_iam_role" "gha_deploy" {
  name                 = "bahn-pulse-gha-deploy"
  description          = "GitHub Actions: build and terraform apply of the live stack (production environment)."
  assume_role_policy   = data.aws_iam_policy_document.trust_deploy.json
  max_session_duration = 3600
}

# PowerUserAccess: everything except IAM, Organizations and account management.
resource "aws_iam_role_policy_attachment" "gha_deploy_poweruser" {
  role       = aws_iam_role.gha_deploy.name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

# IAM only for the project's own service roles. Being able to create a role and pass it to a
# Lambda is admin-equivalent in practice; the gate is the required reviewer on `production`.
resource "aws_iam_role_policy" "gha_deploy_iam" {
  name = "project-iam"
  role = aws_iam_role.gha_deploy.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadIam"
        Effect   = "Allow"
        Action   = ["iam:Get*", "iam:List*"]
        Resource = "*"
      },
      {
        Sid    = "ProjectRoles"
        Effect = "Allow"
        Action = [
          "iam:CreateRole", "iam:DeleteRole", "iam:UpdateRole", "iam:UpdateAssumeRolePolicy",
          "iam:TagRole", "iam:UntagRole", "iam:PutRolePolicy", "iam:DeleteRolePolicy",
          "iam:AttachRolePolicy", "iam:DetachRolePolicy", "iam:PassRole",
        ]
        Resource = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/bahn-pulse-*"
      },
      {
        Sid    = "NotTheCiRoles"
        Effect = "Deny"
        Action = ["iam:*"]
        Resource = [
          "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/bahn-pulse-gha-*",
          aws_iam_openid_connect_provider.github.arn,
        ]
      },
      {
        Sid      = "NoAdminPolicies"
        Effect   = "Deny"
        Action   = ["iam:AttachRolePolicy"]
        Resource = "*"
        Condition = {
          ArnLike = {
            "iam:PolicyARN" = [
              "arn:aws:iam::aws:policy/AdministratorAccess",
              "arn:aws:iam::aws:policy/IAMFullAccess",
              "arn:aws:iam::aws:policy/PowerUserAccess",
            ]
          }
        }
      },
      {
        # The Free plan must stay: Organizations / IAM Identity Center would force the Paid plan.
        Sid      = "NoAccountLevelChanges"
        Effect   = "Deny"
        Action   = ["organizations:*", "sso:*", "sso-directory:*", "identitystore:*", "account:*", "billing:*"]
        Resource = "*"
      },
    ]
  })
}

output "github_plan_role_arn" {
  value = aws_iam_role.gha_plan.arn
}

output "github_deploy_role_arn" {
  value = aws_iam_role.gha_deploy.arn
}
