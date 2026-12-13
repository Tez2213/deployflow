# ---------- SNS: one topic for approvals, pipeline events and alarms ----------
resource "aws_sns_topic" "notifications" {
  name              = "${var.project}-notifications"
  kms_master_key_id = aws_kms_key.sns.arn # encrypted at rest with our own KMS key
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.notifications.arn
  protocol  = "email"
  endpoint  = var.notification_email
}

resource "aws_sns_topic_policy" "notifications" {
  arn = aws_sns_topic.notifications.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowEventBridge"
        Effect    = "Allow"
        Principal = { Service = "events.amazonaws.com" }
        Action    = "sns:Publish"
        Resource  = aws_sns_topic.notifications.arn
      },
      {
        Sid       = "AllowCloudWatchAlarms"
        Effect    = "Allow"
        Principal = { Service = "cloudwatch.amazonaws.com" }
        Action    = "sns:Publish"
        Resource  = aws_sns_topic.notifications.arn
      },
      {
        Sid       = "AllowAccount"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${local.account_id}:root" }
        Action    = "sns:Publish"
        Resource  = aws_sns_topic.notifications.arn
      }
    ]
  })
}

# The default AWS-managed SNS key does not let EventBridge/CloudWatch publish, so use a customer key.
resource "aws_kms_key" "sns" {
  description             = "${var.project} SNS encryption key"
  deletion_window_in_days = 7
  enable_key_rotation     = true
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AccountAdmin"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${local.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "AllowServicesToEncrypt"
        Effect    = "Allow"
        Principal = { Service = ["events.amazonaws.com", "cloudwatch.amazonaws.com", "codepipeline.amazonaws.com"] }
        Action    = ["kms:GenerateDataKey*", "kms:Decrypt"]
        Resource  = "*"
      }
    ]
  })
}

# ---------- EventBridge: pipeline events -> readable email ----------
resource "aws_cloudwatch_event_rule" "pipeline_state" {
  name        = "${var.project}-pipeline-state"
  description = "DeployFlow pipeline started / succeeded / failed"
  event_pattern = jsonencode({
    source        = ["aws.codepipeline"]
    "detail-type" = ["CodePipeline Pipeline Execution State Change"]
    detail = {
      pipeline = [aws_codepipeline.main.name]
      state    = ["STARTED", "SUCCEEDED", "FAILED", "STOPPED"]
    }
  })
}

resource "aws_cloudwatch_event_target" "pipeline_state" {
  rule = aws_cloudwatch_event_rule.pipeline_state.name
  arn  = aws_sns_topic.notifications.arn
  input_transformer {
    input_paths = {
      pipeline  = "$.detail.pipeline"
      state     = "$.detail.state"
      execution = "$.detail.execution-id"
      time      = "$.time"
    }
    input_template = "\"[DeployFlow] Pipeline <pipeline> is <state> (execution <execution>) at <time>. Dashboard: ${module.site["prod"].url}/dashboard/\""
  }
}

resource "aws_cloudwatch_event_rule" "stage_failed" {
  name        = "${var.project}-stage-failed"
  description = "A deploy stage failed (and will roll back)"
  event_pattern = jsonencode({
    source        = ["aws.codepipeline"]
    "detail-type" = ["CodePipeline Stage Execution State Change"]
    detail = {
      pipeline = [aws_codepipeline.main.name]
      state    = ["FAILED"]
    }
  })
}

resource "aws_cloudwatch_event_target" "stage_failed" {
  rule = aws_cloudwatch_event_rule.stage_failed.name
  arn  = aws_sns_topic.notifications.arn
  input_transformer {
    input_paths = {
      stage     = "$.detail.stage"
      execution = "$.detail.execution-id"
    }
    input_template = "\"[DeployFlow] Stage <stage> FAILED in execution <execution>. Automatic rollback to the last successful release has been triggered.\""
  }
}
