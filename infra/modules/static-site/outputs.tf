output "bucket_name" { value = aws_s3_bucket.site.bucket }
output "bucket_arn" { value = aws_s3_bucket.site.arn }

output "distribution_id" {
  value = var.use_cloudfront ? aws_cloudfront_distribution.site[0].id : ""
}

output "distribution_arn" {
  value = var.use_cloudfront ? aws_cloudfront_distribution.site[0].arn : ""
}

output "url" {
  value = var.use_cloudfront ? "https://${aws_cloudfront_distribution.site[0].domain_name}" : "http://${aws_s3_bucket_website_configuration.site[0].website_endpoint}"
}
