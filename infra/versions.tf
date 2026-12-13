terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.7"
    }
  }

  # Remote state in S3 (bucket created once with the AWS CLI — see BUILD_STEPS.md).
  # use_lockfile = native S3 state locking, no DynamoDB lock table needed (Terraform >= 1.10).
  backend "s3" {
    bucket       = "deployflow-tfstate-251929332238"
    key          = "deployflow/terraform.tfstate"
    region       = "ap-south-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      Project   = "DeployFlow"
      ManagedBy = "Terraform"
      Course    = "IT317E-DevOps"
    }
  }
}
