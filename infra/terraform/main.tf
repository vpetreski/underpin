locals {
  arn_suffix = "${var.region}:${var.account_id}"

  # The credentials that exist, and the workloads that may read each. RDS makes and rotates `owner`; Terraform creates
  # the other two empty, and their values are written by hand. No secret value ever reaches the state.
  secrets = {
    owner = { arn = module.database.owner_secret_arn, readers = ["migrate"] }
    app   = { arn = aws_secretsmanager_secret.this["app"].arn, readers = ["jobs", "migrate", "web"] }
    rails = { arn = aws_secretsmanager_secret.this["rails"].arn, readers = ["jobs", "migrate", "web"] }
  }

  # Environment variable => key in the secret.
  secret_env = {
    web = {
      app   = { PGUSER = "username", PGPASSWORD = "password" }
      rails = { SECRET_KEY_BASE = "secret_key_base" }
    }
    jobs = {
      app   = { PGUSER = "username", PGPASSWORD = "password" }
      rails = { SECRET_KEY_BASE = "secret_key_base" }
    }
    migrate = {
      owner = { PGUSER = "username", PGPASSWORD = "password" }
      app   = { APP_DB_USER = "username", APP_DB_PASSWORD = "password" }
      rails = { SECRET_KEY_BASE = "secret_key_base" }
    }
  }

  # The appetite pods are not here: they call nothing in AWS, so they have no identity to steal.
  workloads = {
    web     = { invokes = [module.appetite.alias_arn] }
    jobs    = { invokes = [module.appetite.alias_arn] }
    migrate = { invokes = [] }
  }
}

module "network" {
  source = "./modules/network"

  name   = var.name
  region = var.region
  zones  = var.zones
}

module "cluster" {
  source = "./modules/cluster"

  name           = var.name
  kms_key_arn    = aws_kms_key.this.arn
  subnet_ids     = module.network.private_subnet_ids
  admin_role_arn = var.admin_role_arn
  admin_cidrs    = var.admin_cidrs
}

module "database" {
  source = "./modules/database"

  name                       = var.name
  kms_key_arn                = aws_kms_key.this.arn
  vpc_id                     = module.network.vpc_id
  subnet_ids                 = module.network.database_subnet_ids
  allowed_security_group_ids = { cluster = module.cluster.security_group_id }
}

module "registry" {
  source = "./modules/registry"

  name                = var.name
  repositories        = ["appetite", "monolith"]
  kms_key_arn         = aws_kms_key.this.arn
  github_subject      = var.github_subject
  lambda_function_arn = "arn:aws:lambda:${local.arn_suffix}:function:${var.name}-appetite"
}

module "appetite" {
  source = "./modules/function"

  name        = "${var.name}-appetite"
  image_uri   = "${module.registry.repository_urls["appetite"]}@${var.appetite_digest}"
  command     = var.appetite_lambda_command
  kms_key_arn = aws_kms_key.this.arn
}

module "identity" {
  source   = "./modules/identity"
  for_each = local.workloads

  name            = "${var.name}-${each.key}"
  cluster_name    = module.cluster.name
  namespace       = var.name
  service_account = each.key
  secret_arns     = [for secret in local.secrets : secret.arn if contains(secret.readers, each.key)]
  kms_key_arn     = aws_kms_key.this.arn
  function_arns   = each.value.invokes
}

module "alarms" {
  source = "./modules/alarms"

  name           = var.name
  log_group_name = module.cluster.application_log_group_name
  function_name  = module.appetite.name
  kms_key_arn    = aws_kms_key.this.arn
}

resource "aws_secretsmanager_secret" "this" {
  for_each = toset(["app", "rails"])

  name       = "${var.name}/${each.key}"
  kms_key_id = aws_kms_key.this.arn
}
