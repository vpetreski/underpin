locals {
  arn_suffix = "${var.region}:${var.account_id}"

  # The credentials that exist, the workloads that may read each, and what each becomes in the pod: environment variable =>
  # key in the secret. Terraform creates them empty and their values are written by hand, so no value ever reaches the state.
  secrets = {
    owner = {
      readers = ["migrate"]
      env     = { DATABASE_USER = "username", DATABASE_PASSWORD = "password" }
    }
    app = {
      readers = ["jobs", "web"]
      env     = { DATABASE_USER = "username", DATABASE_PASSWORD = "password" }
    }
    rails = {
      readers = ["jobs", "migrate", "web"]
      env     = { SECRET_KEY_BASE = "secret_key_base" }
    }
    tokens = {
      readers = ["web"]
      env     = { TOKEN_SIGNING_KEY = "private_key" }
    }
  }

  # The appetite pods are not here: they call nothing in AWS, so they have no identity to steal.
  workloads = {
    web     = { asks = [module.appetite.alias_arn] }
    jobs    = { asks = [module.appetite.alias_arn] }
    migrate = { asks = [] }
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
  secret_arns     = [for name, secret in local.secrets : aws_secretsmanager_secret.this[name].arn if contains(secret.readers, each.key)]
  kms_key_arn     = aws_kms_key.this.arn
  function_arns   = each.value.asks
}

module "alarms" {
  source = "./modules/alarms"

  name           = var.name
  log_group_name = module.cluster.application_log_group_name
  function_name  = module.appetite.name
  kms_key_arn    = aws_kms_key.this.arn
}

resource "aws_secretsmanager_secret" "this" {
  for_each = local.secrets

  name       = "${var.name}/${each.key}"
  kms_key_id = aws_kms_key.this.arn
}
