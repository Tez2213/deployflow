variable "region" {
  description = "AWS region for everything except CloudFront (global)"
  type        = string
  default     = "ap-south-1"
}

variable "project" {
  description = "Name prefix for all resources"
  type        = string
  default     = "deployflow"
}

variable "environments" {
  description = "Environments in promotion order"
  type        = list(string)
  default     = ["dev", "staging", "prod"]
}

variable "github_repo" {
  description = "GitHub repository in owner/name form"
  type        = string
  default     = "Tez2213/deployflow"
}

variable "github_branch" {
  description = "Branch that triggers the pipeline"
  type        = string
  default     = "main"
}

variable "notification_email" {
  description = "Receives approval requests, pipeline results and alarms"
  type        = string
  default     = "tejasvi.2428it1079@kiet.edu"
}

variable "use_cloudfront" {
  description = "Serve each environment through CloudFront. Needs a CloudFront-verified AWS account; false = S3 website endpoints."
  type        = bool
  default     = false
}

variable "github_immutable_subject" {
  description = "GitHub's immutable OIDC subject prefix for the repo (owner@id/repo@id). See: gh api repos/OWNER/REPO/actions/oidc/customization/sub"
  type        = string
  default     = "repo:Tez2213@178496036/deployflow@1495211341"
}
