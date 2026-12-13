output "site_urls" {
  description = "CloudFront URL of each environment"
  value       = { for e in var.environments : e => module.site[e].url }
}

output "bucket_names" {
  value = { for e in var.environments : e => module.site[e].bucket_name }
}

output "distribution_ids" {
  value = { for e in var.environments : e => module.site[e].distribution_id }
}

output "api_url" {
  value = "${aws_apigatewayv2_api.dashboard.api_endpoint}/status"
}

output "releases_bucket" {
  value = aws_s3_bucket.releases.bucket
}

output "deployments_table" {
  value = aws_dynamodb_table.deployments.name
}

output "sns_topic_arn" {
  value = aws_sns_topic.notifications.arn
}

output "gha_build_role_arn" {
  value = aws_iam_role.gha_build.arn
}

output "gha_deploy_role_arns" {
  value = { for e in var.environments : e => aws_iam_role.gha_deploy[e].arn }
}

output "cloudwatch_dashboard_url" {
  value = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards/dashboard/DeployFlow"
}
