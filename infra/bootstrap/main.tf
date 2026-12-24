# Run once by hand with admin credentials (docs/mirror-setup.md). Everything after it goes through CI.

data "aws_caller_identity" "current" {}

locals {
  account_id    = data.aws_caller_identity.current.account_id
  state_bucket  = "gettowork-tfstate-${local.account_id}"
  mirror_bucket = "gettowork-mirror-${local.account_id}"

  # Repositories created after 2026-07-15 put owner and repository IDs in the OIDC subject; the
  # older `repo:owner/name` form never matches here.
  # https://github.blog/changelog/2026-04-23-immutable-subject-claims-for-github-actions-oidc-tokens
  github_subject = "repo:reconbot@25966/get-to-work@1510184043"
}

resource "aws_s3_bucket" "state" {
  bucket = local.state_bucket

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# An account holds one provider per URL, so reuse it when another project already made it.
resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_github_oidc_provider ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 0 : 1
  url   = "https://token.actions.githubusercontent.com"
}

locals {
  oidc_provider_arn = one(concat(
    aws_iam_openid_connect_provider.github[*].arn,
    data.aws_iam_openid_connect_provider.github[*].arn,
  ))

  roles = {
    plan  = { subject = "${local.github_subject}:pull_request" }
    apply = { subject = "${local.github_subject}:ref:refs/heads/main" }
  }
}

data "aws_iam_policy_document" "trust" {
  for_each = local.roles

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [each.value.subject]
    }
  }
}

resource "aws_iam_role" "ci" {
  for_each           = local.roles
  name               = "gettowork-ci-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.trust[each.key].json
}

# Enough to refresh and plan infra/mirror, and nothing outside this project where IAM allows a scope.
data "aws_iam_policy_document" "plan" {
  statement {
    sid       = "ReadState"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.state.arn}/mirror.tfstate"]
  }

  statement {
    sid       = "ListState"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }

  statement {
    sid       = "ReadMirrorBucket"
    actions   = ["s3:Get*", "s3:List*"]
    resources = ["arn:aws:s3:::${local.mirror_bucket}"]
  }

  statement {
    sid     = "ReadProject"
    actions = ["iam:Get*", "iam:List*", "lambda:Get*", "lambda:List*", "scheduler:Get*", "scheduler:List*"]
    resources = [
      "arn:aws:iam::${local.account_id}:role/gettowork-*",
      "arn:aws:lambda:us-east-1:${local.account_id}:function:gettowork-*",
      "arn:aws:scheduler:us-east-1:${local.account_id}:schedule/default/gettowork-*",
    ]
  }

  # CloudFront IDs are random and DescribeLogGroups is account-wide, so neither can be scoped by name.
  statement {
    sid       = "ReadUnscoped"
    actions   = ["cloudfront:Describe*", "cloudfront:Get*", "cloudfront:List*", "logs:DescribeLogGroups", "logs:ListTagsForResource"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "plan" {
  for_each = local.roles
  name     = "read"
  role     = aws_iam_role.ci[each.key].id
  policy   = data.aws_iam_policy_document.plan.json
}

data "aws_iam_policy_document" "apply" {
  statement {
    sid       = "WriteState"
    actions   = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/mirror.tfstate", "${aws_s3_bucket.state.arn}/mirror.tfstate.tflock"]
  }

  statement {
    sid     = "ManageProject"
    actions = ["s3:*", "lambda:*", "scheduler:*", "logs:*"]
    resources = [
      "arn:aws:s3:::${local.mirror_bucket}",
      "arn:aws:s3:::${local.mirror_bucket}/*",
      "arn:aws:lambda:us-east-1:${local.account_id}:function:gettowork-*",
      "arn:aws:scheduler:us-east-1:${local.account_id}:schedule/default/gettowork-*",
      "arn:aws:logs:us-east-1:${local.account_id}:log-group:/aws/lambda/gettowork-*",
    ]
  }

  statement {
    sid       = "ManageCloudFront"
    actions   = ["cloudfront:*"]
    resources = ["*"]
  }

  # Creating or re-policying a role requires the boundary below, so CI can't mint itself an admin.
  statement {
    sid       = "CreateBoundedRoles"
    actions   = ["iam:CreateRole", "iam:PutRolePolicy", "iam:PutRolePermissionsBoundary"]
    resources = ["arn:aws:iam::${local.account_id}:role/gettowork-mirror-*"]

    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.boundary.arn]
    }
  }

  statement {
    sid = "ManageRoles"
    actions = [
      "iam:DeleteRole", "iam:DeleteRolePolicy", "iam:TagRole", "iam:UntagRole",
      "iam:UpdateAssumeRolePolicy", "iam:UpdateRole",
    ]
    resources = ["arn:aws:iam::${local.account_id}:role/gettowork-mirror-*"]
  }

  statement {
    sid       = "PassRoles"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/gettowork-mirror-*"]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["lambda.amazonaws.com", "scheduler.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "apply" {
  name   = "write"
  role   = aws_iam_role.ci["apply"].id
  policy = data.aws_iam_policy_document.apply.json
}

# The most any role CI creates can ever do.
data "aws_iam_policy_document" "boundary" {
  statement {
    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::${local.mirror_bucket}/*"]
  }

  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["arn:aws:logs:us-east-1:${local.account_id}:log-group:/aws/lambda/gettowork-*"]
  }

  statement {
    actions   = ["lambda:InvokeFunction"]
    resources = ["arn:aws:lambda:us-east-1:${local.account_id}:function:gettowork-*"]
  }
}

resource "aws_iam_policy" "boundary" {
  name   = "gettowork-boundary"
  policy = data.aws_iam_policy_document.boundary.json
}
