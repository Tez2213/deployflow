# One isolated website environment: private S3 bucket + CloudFront distribution.
# Instantiated three times (dev, staging, prod) from the root module.

data "aws_caller_identity" "current" {}

locals {
  name = "${var.project}-${var.env}"
}

# ---------- S3 bucket (private origin) ----------
resource "aws_s3_bucket" "site" {
  bucket        = "${local.name}-site-${data.aws_caller_identity.current.account_id}"
  force_destroy = true # lets `terraform destroy` empty the bucket after the exam
}

# CloudFront mode: bucket fully private (only CloudFront can read it).
# S3-website mode: objects must be publicly readable, so public *policies* are allowed (ACLs stay blocked).
resource "aws_s3_bucket_public_access_block" "site" {
  bucket                  = aws_s3_bucket.site.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = var.use_cloudfront
  restrict_public_buckets = var.use_cloudfront
}

# ---------- S3 static website hosting (used while use_cloudfront = false) ----------
resource "aws_s3_bucket_website_configuration" "site" {
  count  = var.use_cloudfront ? 0 : 1
  bucket = aws_s3_bucket.site.id
  index_document { suffix = "index.html" } # also resolves /dashboard/ -> /dashboard/index.html
  error_document { key = "404.html" }
}

resource "aws_s3_bucket_ownership_controls" "site" {
  bucket = aws_s3_bucket.site.id
  rule { object_ownership = "BucketOwnerEnforced" } # ACLs disabled
}

resource "aws_s3_bucket_server_side_encryption_configuration" "site" {
  bucket = aws_s3_bucket.site.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_versioning" "site" {
  bucket = aws_s3_bucket.site.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_lifecycle_configuration" "site" {
  bucket = aws_s3_bucket.site.id
  rule {
    id     = "expire-old-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration { noncurrent_days = 30 }
  }
}

# ---------- CloudFront ----------
resource "aws_cloudfront_origin_access_control" "site" {
  count = var.use_cloudfront ? 1 : 0

  name                              = "${local.name}-oac"
  description                       = "CloudFront -> S3 access for ${local.name}"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# Static export writes /dashboard/index.html. S3 REST origins do not resolve "index.html"
# for sub-folders, so this tiny function rewrites /dashboard/ -> /dashboard/index.html at the edge.
resource "aws_cloudfront_function" "rewrite" {
  count = var.use_cloudfront ? 1 : 0

  name    = "${local.name}-index-rewrite"
  runtime = "cloudfront-js-2.0"
  publish = true
  code    = <<-JS
    function handler(event) {
      var req = event.request;
      if (req.uri.endsWith('/')) { req.uri += 'index.html'; }
      else if (!req.uri.split('/').pop().includes('.')) { req.uri += '/index.html'; }
      return req;
    }
  JS
}

data "aws_cloudfront_cache_policy" "optimized" {
  name = "Managed-CachingOptimized"
}

data "aws_cloudfront_response_headers_policy" "security" {
  name = "Managed-SecurityHeadersPolicy" # HSTS, X-Frame-Options, X-Content-Type-Options, Referrer-Policy, XSS
}

resource "aws_cloudfront_distribution" "site" {
  count = var.use_cloudfront ? 1 : 0

  enabled             = true
  comment             = "${local.name} static website"
  default_root_object = "index.html"
  price_class         = "PriceClass_200" # includes India edge locations
  http_version        = "http2and3"
  is_ipv6_enabled     = true

  origin {
    origin_id                = "s3-${local.name}"
    domain_name              = aws_s3_bucket.site.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.site[0].id
  }

  default_cache_behavior {
    target_origin_id           = "s3-${local.name}"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD", "OPTIONS"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = data.aws_cloudfront_cache_policy.optimized.id
    response_headers_policy_id = data.aws_cloudfront_response_headers_policy.security.id

    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.rewrite[0].arn
    }
  }

  # A missing object in a private bucket returns 403 -> show our 404 page instead
  custom_error_response {
    error_code            = 403
    response_code         = 404
    response_page_path    = "/404.html"
    error_caching_min_ttl = 10
  }
  custom_error_response {
    error_code            = 404
    response_code         = 404
    response_page_path    = "/404.html"
    error_caching_min_ttl = 10
  }

  restrictions {
    geo_restriction { restriction_type = "none" }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }

  tags = { Environment = var.env }
}

# CloudFront mode: only THIS distribution may read, and plain HTTP access to S3 is denied.
# S3-website mode: anyone may READ objects (GET only) - no list, write or delete.
# (The S3 website endpoint is HTTP-only, so the HTTPS-only deny cannot be used in that mode.)
resource "aws_s3_bucket_policy" "site" {
  bucket = aws_s3_bucket.site.id
  policy = var.use_cloudfront ? jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowCloudFrontOAC"
        Effect    = "Allow"
        Principal = { Service = "cloudfront.amazonaws.com" }
        Action    = "s3:GetObject"
        Resource  = "${aws_s3_bucket.site.arn}/*"
        Condition = { StringEquals = { "AWS:SourceArn" = aws_cloudfront_distribution.site[0].arn } }
      },
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.site.arn, "${aws_s3_bucket.site.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      }
    ]
    }) : jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "PublicReadForWebsite"
      Effect    = "Allow"
      Principal = "*"
      Action    = "s3:GetObject"
      Resource  = "${aws_s3_bucket.site.arn}/*"
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.site]
}
