# ---------- GitHub Actions -> AWS with OIDC (no AWS keys stored in GitHub) ----------
# GitHub issues a short-lived signed token for each workflow job; AWS STS trusts it only for
# this repository, and each IAM role below only for a specific branch / GitHub Environment.

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

locals {
  oidc_arn = data.aws_iam_openid_connect_provider.github.arn
}

data "aws_iam_policy_document" "trust_build" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values = [ # only the main branch can build (classic + immutable subject formats)
        "repo:${var.github_repo}:ref:refs/heads/${var.github_branch}",
        "${var.github_immutable_subject}:ref:refs/heads/${var.github_branch}",
      ]
    }
  }
}

data "aws_iam_policy_document" "trust_deploy" {
  for_each = local.envs
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values = [ # only jobs running in THIS GitHub Environment
        "repo:${var.github_repo}:environment:${each.key}",
        "${var.github_immutable_subject}:environment:${each.key}",
      ]
    }
  }
}

# ---------- Releases bucket: every build is stored here as an immutable release (used for rollback) ----------
resource "aws_s3_bucket" "releases" {
  bucket        = "${var.project}-releases-${local.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "releases" {
  bucket                  = aws_s3_bucket.releases.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "releases" {
  bucket = aws_s3_bucket.releases.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "releases" {
  bucket = aws_s3_bucket.releases.id
  rule {
    id     = "expire-old-releases"
    status = "Enabled"
    filter {}
    expiration { days = 60 }
  }
}

# ---------- Build role: upload the release, record the build ----------
resource "aws_iam_role" "gha_build" {
  name                 = "${var.project}-gha-build"
  assume_role_policy   = data.aws_iam_policy_document.trust_build.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "gha_build" {
  role = aws_iam_role.gha_build.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject"]
        Resource = "${aws_s3_bucket.releases.arn}/releases/*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = aws_s3_bucket.releases.arn
      },
      {
        Effect    = "Allow"
        Action    = ["dynamodb:PutItem"]
        Resource  = aws_dynamodb_table.deployments.arn
        Condition = { "ForAllValues:StringEquals" = { "dynamodb:LeadingKeys" = ["build"] } }
      }
    ]
  })
}

# ---------- Deploy roles: one per environment, each limited to its own bucket ----------
resource "aws_iam_role" "gha_deploy" {
  for_each           = local.envs
  name               = "${var.project}-gha-deploy-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.trust_deploy[each.key].json
}

resource "aws_iam_role_policy" "gha_deploy" {
  for_each = local.envs
  role     = aws_iam_role.gha_deploy[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Sid      = "ReadReleases"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:ListBucket"]
        Resource = [aws_s3_bucket.releases.arn, "${aws_s3_bucket.releases.arn}/releases/*"]
      },
      {
        Sid      = "OnlyThisEnvironmentsBucket"
        Effect   = "Allow"
        Action   = ["s3:ListBucket", "s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = [module.site[each.key].bucket_arn, "${module.site[each.key].bucket_arn}/*"]
      },
      {
        Sid       = "OnlyThisEnvironmentsRecords"
        Effect    = "Allow"
        Action    = ["dynamodb:PutItem", "dynamodb:Query"]
        Resource  = aws_dynamodb_table.deployments.arn
        Condition = { "ForAllValues:StringEquals" = { "dynamodb:LeadingKeys" = [each.key] } }
      },
      {
        Sid      = "Notify"
        Effect   = "Allow"
        Action   = ["sns:Publish"]
        Resource = aws_sns_topic.notifications.arn
      },
      {
        Effect   = "Allow"
        Action   = ["kms:GenerateDataKey*", "kms:Decrypt"]
        Resource = aws_kms_key.sns.arn
      }
      ], var.use_cloudfront ? [{
        Sid      = "InvalidateOnlyThisDistribution"
        Effect   = "Allow"
        Action   = ["cloudfront:CreateInvalidation", "cloudfront:GetInvalidation"]
        Resource = module.site[each.key].distribution_arn
    }] : [])
  })
}
