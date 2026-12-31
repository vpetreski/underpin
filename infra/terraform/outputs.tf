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
        for workload in keys(local.workloads) : workload => [
          for name, secret in local.secrets : { name = name, arn = aws_secretsmanager_secret.this[name].arn, env = secret.env }
          if contains(secret.readers, workload)
        ]
      }
    }
  })
}

output "appetite_function_url" {
  description = "`appetiteUrl` in the chart, to ask Lambda instead of the pods. It answers only requests that are signed with an AWS identity."
  value       = module.appetite.url
}

output "database_master_secret_arn" {
  description = "Used once, by a person, to make the two database roles. No workload may read it."
  value       = module.database.master_secret_arn
}

output "ci_role_arn" {
  description = "The role the image workflow assumes."
  value       = module.registry.ci_role_arn
}
