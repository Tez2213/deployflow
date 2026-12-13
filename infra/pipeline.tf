locals {
  pipeline_name = "${var.project}-pipeline"
  build_project = "${var.project}-build"
}

# ---------- Artifact bucket (CodePipeline hands files between stages through here) ----------
resource "aws_s3_bucket" "artifacts" {
  bucket        = "${var.project}-artifacts-${local.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket                  = aws_s3_bucket.artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  rule {
    id     = "expire-artifacts"
    status = "Enabled"
    filter {}
    expiration { days = 30 }
  }
}

# ---------- GitHub connection (needs ONE manual click in the console to authorize) ----------
resource "aws_codeconnections_connection" "github" {
  name          = "${var.project}-github"
  provider_type = "GitHub"
}

# ---------- CloudWatch log groups for CodeBuild ----------
resource "aws_cloudwatch_log_group" "codebuild" {
  for_each          = toset(concat(["build"], var.environments))
  name              = "/aws/codebuild/${var.project}-${each.key == "build" ? "build" : "deploy-${each.key}"}"
  retention_in_days = 14
}

# ---------- IAM: CodeBuild "build" role ----------
data "aws_iam_policy_document" "codebuild_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["codebuild.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "build" {
  name               = "${var.project}-codebuild-build"
  assume_role_policy = data.aws_iam_policy_document.codebuild_assume.json
}

resource "aws_iam_role_policy" "build" {
  role = aws_iam_role.build.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.codebuild["build"].arn}:*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject"]
        Resource = "${aws_s3_bucket.artifacts.arn}/*"
      },
      {
        Effect   = "Allow"
        Action   = ["codebuild:CreateReportGroup", "codebuild:CreateReport", "codebuild:UpdateReport", "codebuild:BatchPutTestCases"]
        Resource = "arn:aws:codebuild:${var.region}:${local.account_id}:report-group/${local.build_project}-*"
      },
      {
        Effect   = "Allow"
        Action   = ["codepipeline:GetPipelineExecution"]
        Resource = "arn:aws:codepipeline:${var.region}:${local.account_id}:${local.pipeline_name}"
      }
    ]
  })
}

resource "aws_codebuild_project" "build" {
  name          = local.build_project
  description   = "CI: install, audit, type-check, test and build the Next.js site once"
  service_role  = aws_iam_role.build.arn
  build_timeout = 20

  source {
    type      = "CODEPIPELINE"
    buildspec = "buildspecs/build.yml"
  }
  artifacts { type = "CODEPIPELINE" }

  environment {
    compute_type = "BUILD_GENERAL1_SMALL"
    image        = "aws/codebuild/amazonlinux-x86_64-standard:5.0"
    type         = "LINUX_CONTAINER"
    environment_variable {
      name  = "PIPELINE_NAME"
      value = local.pipeline_name
    }
  }

  cache {
    type  = "LOCAL"
    modes = ["LOCAL_SOURCE_CACHE"]
  }

  logs_config {
    cloudwatch_logs { group_name = aws_cloudwatch_log_group.codebuild["build"].name }
  }
}

# ---------- IAM: one deploy role PER environment (dev role cannot touch prod) ----------
resource "aws_iam_role" "deploy" {
  for_each           = local.envs
  name               = "${var.project}-codebuild-deploy-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.codebuild_assume.json
}

resource "aws_iam_role_policy" "deploy" {
  for_each = local.envs
  role     = aws_iam_role.deploy[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.codebuild[each.key].arn}:*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:GetObjectVersion"]
        Resource = "${aws_s3_bucket.artifacts.arn}/*"
      },
      {
        Sid      = "OnlyThisEnvironmentsBucket"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = module.site[each.key].bucket_arn
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${module.site[each.key].bucket_arn}/*"
      },
      {
        Sid      = "OnlyThisEnvironmentsDistribution"
        Effect   = "Allow"
        Action   = ["cloudfront:CreateInvalidation", "cloudfront:GetInvalidation"]
        Resource = module.site[each.key].distribution_arn
      },
      {
        Effect   = "Allow"
        Action   = ["dynamodb:PutItem"]
        Resource = aws_dynamodb_table.deployments.arn
        Condition = {
          "ForAllValues:StringEquals" = { "dynamodb:LeadingKeys" = [each.key] } # can only write its own env's records
        }
      },
      {
        Effect   = "Allow"
        Action   = ["codepipeline:GetPipelineExecution"]
        Resource = "arn:aws:codepipeline:${var.region}:${local.account_id}:${local.pipeline_name}"
      }
    ]
  })
}

resource "aws_codebuild_project" "deploy" {
  for_each      = local.envs
  name          = "${var.project}-deploy-${each.key}"
  description   = "CD: deploy the release to ${each.key}, invalidate CloudFront, health check"
  service_role  = aws_iam_role.deploy[each.key].arn
  build_timeout = 20

  source {
    type      = "CODEPIPELINE"
    buildspec = file("${path.module}/../buildspecs/deploy.yml")
  }
  artifacts { type = "CODEPIPELINE" }

  environment {
    compute_type = "BUILD_GENERAL1_SMALL"
    image        = "aws/codebuild/amazonlinux-x86_64-standard:5.0"
    type         = "LINUX_CONTAINER"

    dynamic "environment_variable" {
      for_each = {
        ENV_NAME          = each.key
        BUCKET            = module.site[each.key].bucket_name
        DISTRIBUTION_ID   = module.site[each.key].distribution_id
        SITE_URL          = module.site[each.key].url
        API_URL           = aws_apigatewayv2_api.dashboard.api_endpoint
        DEPLOYMENTS_TABLE = aws_dynamodb_table.deployments.name
        PIPELINE_NAME     = local.pipeline_name
      }
      content {
        name  = environment_variable.key
        value = environment_variable.value
      }
    }
  }

  logs_config {
    cloudwatch_logs { group_name = aws_cloudwatch_log_group.codebuild[each.key].name }
  }
}

# ---------- IAM: CodePipeline role ----------
resource "aws_iam_role" "pipeline" {
  name = "${var.project}-codepipeline"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "codepipeline.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "pipeline" {
  role = aws_iam_role.pipeline.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject", "s3:GetBucketVersioning", "s3:ListBucket"]
        Resource = [aws_s3_bucket.artifacts.arn, "${aws_s3_bucket.artifacts.arn}/*"]
      },
      {
        Effect = "Allow"
        Action = ["codebuild:StartBuild", "codebuild:BatchGetBuilds"]
        Resource = concat(
          [aws_codebuild_project.build.arn],
          [for p in aws_codebuild_project.deploy : p.arn]
        )
      },
      {
        Effect   = "Allow"
        Action   = ["codeconnections:UseConnection", "codestar-connections:UseConnection"]
        Resource = aws_codeconnections_connection.github.arn
      },
      {
        Effect   = "Allow"
        Action   = ["sns:Publish"]
        Resource = aws_sns_topic.notifications.arn
      },
      {
        Effect   = "Allow"
        Action   = ["kms:GenerateDataKey*", "kms:Decrypt"]
        Resource = aws_kms_key.sns.arn
      }
    ]
  })
}

# ---------- The pipeline ----------
locals {
  deploy_env_vars = jsonencode([
    { name = "PIPELINE_EXECUTION_ID", value = "#{codepipeline.PipelineExecutionId}", type = "PLAINTEXT" }
  ])
}

resource "aws_codepipeline" "main" {
  name          = local.pipeline_name
  pipeline_type = "V2"
  role_arn      = aws_iam_role.pipeline.arn

  artifact_store {
    location = aws_s3_bucket.artifacts.bucket
    type     = "S3"
  }

  # Start automatically on every push to main
  trigger {
    provider_type = "CodeStarSourceConnection"
    git_configuration {
      source_action_name = "GitHub"
      push {
        branches { includes = [var.github_branch] }
      }
    }
  }

  stage {
    name = "Source"
    action {
      name             = "GitHub"
      category         = "Source"
      owner            = "AWS"
      provider         = "CodeStarSourceConnection"
      version          = "1"
      namespace        = "SourceVariables"
      output_artifacts = ["SourceOutput"]
      configuration = {
        ConnectionArn        = aws_codeconnections_connection.github.arn
        FullRepositoryId     = var.github_repo
        BranchName           = var.github_branch
        OutputArtifactFormat = "CODE_ZIP"
      }
    }
  }

  stage {
    name = "BuildAndTest"
    action {
      name             = "BuildAndTest"
      category         = "Build"
      owner            = "AWS"
      provider         = "CodeBuild"
      version          = "1"
      input_artifacts  = ["SourceOutput"]
      output_artifacts = ["BuildOutput"]
      configuration = {
        ProjectName = aws_codebuild_project.build.name
        EnvironmentVariables = jsonencode([
          { name = "COMMIT_ID", value = "#{SourceVariables.CommitId}", type = "PLAINTEXT" },
          { name = "PIPELINE_EXECUTION_ID", value = "#{codepipeline.PipelineExecutionId}", type = "PLAINTEXT" }
        ])
      }
    }
  }

  stage {
    name = "Deploy-Dev"
    action {
      name            = "Deploy-Dev"
      category        = "Build"
      owner           = "AWS"
      provider        = "CodeBuild"
      version         = "1"
      input_artifacts = ["BuildOutput"]
      configuration = {
        ProjectName          = aws_codebuild_project.deploy["dev"].name
        EnvironmentVariables = local.deploy_env_vars
      }
    }
    on_failure { result = "ROLLBACK" } # automated rollback to last successful release
  }

  stage {
    name = "Deploy-Staging"
    action {
      name            = "Deploy-Staging"
      category        = "Build"
      owner           = "AWS"
      provider        = "CodeBuild"
      version         = "1"
      input_artifacts = ["BuildOutput"]
      configuration = {
        ProjectName          = aws_codebuild_project.deploy["staging"].name
        EnvironmentVariables = local.deploy_env_vars
      }
    }
    on_failure { result = "ROLLBACK" }
  }

  stage {
    name = "Approve-Production"
    action {
      name     = "ManualApproval"
      category = "Approval"
      owner    = "AWS"
      provider = "Manual"
      version  = "1"
      configuration = {
        NotificationArn    = aws_sns_topic.notifications.arn
        ExternalEntityLink = "${module.site["staging"].url}/"
        CustomData         = "Staging is healthy with release from commit #{SourceVariables.CommitId}. Review staging, then approve to release to PRODUCTION."
      }
    }
  }

  stage {
    name = "Deploy-Prod"
    action {
      name            = "Deploy-Prod"
      category        = "Build"
      owner           = "AWS"
      provider        = "CodeBuild"
      version         = "1"
      input_artifacts = ["BuildOutput"]
      configuration = {
        ProjectName          = aws_codebuild_project.deploy["prod"].name
        EnvironmentVariables = local.deploy_env_vars
      }
    }
    on_failure { result = "ROLLBACK" }
  }
}
