output "helm_values" {
  description = "Values for infra/chart. No secret in it: only where each one is."
  value = yamlencode({
    images = {
      monolith = { repository = module.registry.repository_urls["monolith"], digest = var.monolith_digest }
      appetite = { repository = module.registry.repository_urls["appetite"], digest = var.appetite_digest }
    }
    database = {
      host  = module.database.host
      peers = [for cidr in module.network.database_cidrs : { ipBlock = { cidr = cidr } }]
    }
    aws = {
      region = var.region
      secrets = {
        for workload, secrets in local.secret_env : workload => [
          for name, env in secrets : { name = name, arn = local.secrets[name].arn, env = env }
        ]
      }
    }
  })
}

output "appetite_function_arn" {
  description = "Set `appetiteUrl` in the chart to this to send decisions to Lambda instead of the pods."
  value       = module.appetite.alias_arn
}

output "ci_role_arn" {
  description = "The role the image workflow assumes."
  value       = module.registry.ci_role_arn
}
