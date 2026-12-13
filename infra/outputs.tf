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

output "pipeline_name" {
  value = aws_codepipeline.main.name
}

output "pipeline_console_url" {
  value = "https://${var.region}.console.aws.amazon.com/codesuite/codepipeline/pipelines/${aws_codepipeline.main.name}/view?region=${var.region}"
}

output "github_connection_arn" {
  description = "Authorize this once in the console (status must become AVAILABLE)"
  value       = aws_codeconnections_connection.github.arn
}

output "github_connection_console_url" {
  value = "https://${var.region}.console.aws.amazon.com/codesuite/settings/connections?region=${var.region}"
}
