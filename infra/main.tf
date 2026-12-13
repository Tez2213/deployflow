data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  envs       = toset(var.environments)
}

# Three isolated environments, each from the same module (DRY Infrastructure as Code).
module "site" {
  source   = "./modules/static-site"
  for_each = local.envs

  project        = var.project
  env            = each.key
  use_cloudfront = var.use_cloudfront
}
