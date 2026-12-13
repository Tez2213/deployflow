locals {
  env_targets = [for e in var.environments : {
    env            = e
    url            = module.site[e].url
    distributionId = module.site[e].distribution_id
  }]
}

# ---------- Deployment history (written by deploy.sh, read by the API) ----------
resource "aws_dynamodb_table" "deployments" {
  name         = "${var.project}-deployments"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "env"
  range_key    = "deployedAt"

  attribute {
    name = "env"
    type = "S"
  }
  attribute {
    name = "deployedAt"
    type = "S"
  }

  point_in_time_recovery { enabled = true }
  server_side_encryption { enabled = true }
}

# ---------- Lambda packaging ----------
data "archive_file" "api" {
  type        = "zip"
  source_dir  = "${path.module}/../lambda/api"
  output_path = "${path.module}/.build/api.zip"
}

data "archive_file" "healthcheck" {
  type        = "zip"
  source_dir  = "${path.module}/../lambda/healthcheck"
  output_path = "${path.module}/.build/healthcheck.zip"
}

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

# ---------- API Lambda (read-only access) ----------
resource "aws_cloudwatch_log_group" "api" {
  name              = "/aws/lambda/${var.project}-api"
  retention_in_days = 14
}

resource "aws_iam_role" "api" {
  name               = "${var.project}-lambda-api"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy" "api" {
  role = aws_iam_role.api.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.api.arn}:*"
      },
      {
        Effect   = "Allow"
        Action   = ["codepipeline:GetPipelineState", "codepipeline:ListPipelineExecutions"]
        Resource = aws_codepipeline.main.arn
      },
      {
        Effect   = "Allow"
        Action   = ["codebuild:ListBuildsForProject", "codebuild:BatchGetBuilds"]
        Resource = concat([aws_codebuild_project.build.arn], [for p in aws_codebuild_project.deploy : p.arn])
      },
      {
        Effect   = "Allow"
        Action   = ["dynamodb:Query"]
        Resource = aws_dynamodb_table.deployments.arn
      },
      {
        Effect   = "Allow"
        Action   = ["cloudwatch:GetMetricData"]
        Resource = "*" # GetMetricData does not support resource-level permissions
      }
    ]
  })
}

resource "aws_lambda_function" "api" {
  function_name    = "${var.project}-api"
  role             = aws_iam_role.api.arn
  runtime          = "nodejs22.x"
  handler          = "index.handler"
  filename         = data.archive_file.api.output_path
  source_code_hash = data.archive_file.api.output_base64sha256
  timeout          = 15
  memory_size      = 256
  architectures    = ["arm64"]

  environment {
    variables = {
      PIPELINE_NAME     = aws_codepipeline.main.name
      DEPLOYMENTS_TABLE = aws_dynamodb_table.deployments.name
      REPO_URL          = "https://github.com/${var.github_repo}"
      BUILD_PROJECTS    = jsonencode(concat([aws_codebuild_project.build.name], [for e in var.environments : aws_codebuild_project.deploy[e].name]))
      ENVIRONMENTS      = jsonencode(local.env_targets)
    }
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.api.name
  }
}

# ---------- HTTP API Gateway ----------
resource "aws_apigatewayv2_api" "dashboard" {
  name          = "${var.project}-api"
  protocol_type = "HTTP"
  description   = "Read-only API feeding the DeployFlow live dashboard"

  cors_configuration {
    allow_origins = concat([for e in var.environments : module.site[e].url], ["http://localhost:3000"])
    allow_methods = ["GET", "OPTIONS"]
    allow_headers = ["content-type"]
    max_age       = 3600
  }
}

resource "aws_apigatewayv2_integration" "api" {
  api_id                 = aws_apigatewayv2_api.dashboard.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.api.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "status" {
  api_id    = aws_apigatewayv2_api.dashboard.id
  route_key = "GET /status"
  target    = "integrations/${aws_apigatewayv2_integration.api.id}"
}

resource "aws_cloudwatch_log_group" "apigw" {
  name              = "/aws/apigateway/${var.project}-api"
  retention_in_days = 14
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.dashboard.id
  name        = "$default"
  auto_deploy = true

  default_route_settings {
    throttling_burst_limit = 20 # protects the AWS APIs behind it from abuse
    throttling_rate_limit  = 10
  }

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.apigw.arn
    format = jsonencode({
      requestId = "$context.requestId", ip = "$context.identity.sourceIp", route = "$context.routeKey",
      status    = "$context.status", latency = "$context.responseLatency", time = "$context.requestTime"
    })
  }
}

resource "aws_lambda_permission" "apigw" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.dashboard.execution_arn}/*/*/status"
}

# ---------- Health-check Lambda (every 5 minutes) ----------
resource "aws_cloudwatch_log_group" "healthcheck" {
  name              = "/aws/lambda/${var.project}-healthcheck"
  retention_in_days = 14
}

resource "aws_iam_role" "healthcheck" {
  name               = "${var.project}-lambda-healthcheck"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy" "healthcheck" {
  role = aws_iam_role.healthcheck.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.healthcheck.arn}:*"
      },
      {
        Effect    = "Allow"
        Action    = ["cloudwatch:PutMetricData"]
        Resource  = "*"
        Condition = { StringEquals = { "cloudwatch:namespace" = "DeployFlow" } } # only our own namespace
      }
    ]
  })
}

resource "aws_lambda_function" "healthcheck" {
  function_name    = "${var.project}-healthcheck"
  role             = aws_iam_role.healthcheck.arn
  runtime          = "nodejs22.x"
  handler          = "index.handler"
  filename         = data.archive_file.healthcheck.output_path
  source_code_hash = data.archive_file.healthcheck.output_base64sha256
  timeout          = 30
  memory_size      = 128
  architectures    = ["arm64"]

  environment {
    variables = { ENVIRONMENTS = jsonencode(local.env_targets) }
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.healthcheck.name
  }
}

resource "aws_cloudwatch_event_rule" "healthcheck" {
  name                = "${var.project}-healthcheck-schedule"
  schedule_expression = "rate(5 minutes)"
}

resource "aws_cloudwatch_event_target" "healthcheck" {
  rule = aws_cloudwatch_event_rule.healthcheck.name
  arn  = aws_lambda_function.healthcheck.arn
}

resource "aws_lambda_permission" "healthcheck" {
  statement_id  = "AllowEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.healthcheck.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.healthcheck.arn
}

# ---------- Alarms ----------
resource "aws_cloudwatch_metric_alarm" "availability" {
  for_each            = local.envs
  alarm_name          = "${var.project}-${each.key}-down"
  alarm_description   = "${each.key} website failed health checks"
  namespace           = "DeployFlow"
  metric_name         = "Availability"
  dimensions          = { Environment = each.key }
  statistic           = "Minimum"
  period              = 300
  evaluation_periods  = 2
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.notifications.arn]
  ok_actions          = [aws_sns_topic.notifications.arn]
}

resource "aws_cloudwatch_metric_alarm" "build_failed" {
  alarm_name          = "${var.project}-build-failed"
  alarm_description   = "The CI build/test stage failed"
  namespace           = "AWS/CodeBuild"
  metric_name         = "FailedBuilds"
  dimensions          = { ProjectName = aws_codebuild_project.build.name }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.notifications.arn]
}

# ---------- CloudWatch dashboard (for the AWS console demo) ----------
resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "DeployFlow"
  dashboard_body = jsonencode({
    widgets = [
      {
        type = "metric", x = 0, y = 0, width = 12, height = 6
        properties = {
          title   = "Availability (1 = up)", region = var.region, stat = "Average", period = 300
          metrics = [for e in var.environments : ["DeployFlow", "Availability", "Environment", e]]
        }
      },
      {
        type = "metric", x = 12, y = 0, width = 12, height = 6
        properties = {
          title   = "Latency (ms)", region = var.region, stat = "Average", period = 300
          metrics = [for e in var.environments : ["DeployFlow", "LatencyMs", "Environment", e]]
        }
      },
      {
        type = "metric", x = 0, y = 6, width = 12, height = 6
        properties = {
          title   = "CloudFront requests", region = "us-east-1", stat = "Sum", period = 3600
          metrics = [for e in var.environments : ["AWS/CloudFront", "Requests", "DistributionId", module.site[e].distribution_id, "Region", "Global", { label = e }]]
        }
      },
      {
        type = "metric", x = 12, y = 6, width = 12, height = 6
        properties = {
          title = "CodeBuild builds", region = var.region, stat = "Sum", period = 3600
          metrics = [
            ["AWS/CodeBuild", "SucceededBuilds", "ProjectName", aws_codebuild_project.build.name],
            ["AWS/CodeBuild", "FailedBuilds", "ProjectName", aws_codebuild_project.build.name]
          ]
        }
      }
    ]
  })
}
