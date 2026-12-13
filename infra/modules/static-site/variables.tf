variable "project" {
  type = string
}

variable "env" {
  type = string
}

variable "use_cloudfront" {
  description = "true = private bucket behind CloudFront (HTTPS, CDN). false = S3 static website endpoint."
  type        = bool
}
