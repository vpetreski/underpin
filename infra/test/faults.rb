# frozen_string_literal: true

# One planted mistake each. A check that stays green with its mistake in place is not a check.
module Faults
  Fault = Data.define(:file, :from, :to, :caught_by, :test)

  def self.terraform(test, caught_by, file, from, to) = Fault.new("terraform/#{file}", from, to, caught_by, test)
  def self.chart(caught_by, file, from, to) = Fault.new("chart/#{file}", from, to, caught_by, nil)

  TERRAFORM = [
    terraform("database", "PUBLIC", "modules/database/main.tf", "publicly_accessible    = false", "publicly_accessible    = true"),
    terraform("database", "PUBLIC", "modules/database/main.tf", "  referenced_security_group_id = each.value\n", "  cidr_ipv4 = \"0.0.0.0/0\"\n"),
    terraform("database", "ENCRYPTION", "modules/database/main.tf", "storage_encrypted     = true", "storage_encrypted     = false"),
    terraform("database", "ENCRYPTION", "modules/database/main.tf", "value = \"1\"", "value = \"0\""),
    terraform("database", "LOSS", "modules/database/main.tf", "deletion_protection       = true", "deletion_protection       = false"),
    terraform("network", "PUBLIC", "modules/network/main.tf", "  route_table_id = aws_route_table.database.id", "  route_table_id = aws_route_table.private.id"),
    terraform("cluster", "PUBLIC", "modules/cluster/main.tf", "endpoint_public_access  = length(var.admin_cidrs) > 0", "endpoint_public_access  = true"),
    terraform("cluster", "ENCRYPTION", "modules/cluster/main.tf", "encrypted   = true", "encrypted   = false"),
    terraform("cluster", "IDENTITY", "modules/cluster/main.tf", "http_put_response_hop_limit = 1", "http_put_response_hop_limit = 2"),
    terraform("cluster", "NETWORK", "modules/cluster/main.tf", "enableNetworkPolicy = \"true\"", "enableNetworkPolicy = \"false\""),
    terraform("platform", "WILDCARD", "modules/identity/main.tf", "Resource = var.secret_arns", "Resource = [\"*\"]"),
    terraform("platform", "WILDCARD", "modules/registry/main.tf", "\"ecr:BatchCheckLayerAvailability\",", "\"ecr:*\","),
    terraform("platform", "SECRETS", "main.tf", "readers = [\"web\"]", "readers = [\"jobs\", \"web\"]"),
    terraform("platform", "ENCRYPTION", "main.tf", "  kms_key_id = aws_kms_key.this.arn\n", ""),
    terraform("platform", "expected failure", "variables.tf", "can(regex(\"^sha256:[0-9a-f]{64}$\", var.appetite_digest))", "length(var.appetite_digest) > 0"),
    terraform("platform", "CHART", "main.tf", "service_account = each.key", "service_account = \"underpin-${each.key}\""),
    terraform("workloads", "expected failure", "modules/function/main.tf", "can(regex(\"@sha256:[0-9a-f]{64}$\", var.image_uri))", "length(var.image_uri) > 0"),
    terraform("platform", "FUNCTION", "variables.tf", "lambda.Appetite::Lambda.call", "app.handler"),
    terraform("workloads", "PUBLIC", "modules/function/main.tf", "\"AWS_IAM\"", "\"NONE\""),
    terraform("workloads", "IMAGE", "modules/registry/main.tf", "\"IMMUTABLE\"", "\"MUTABLE\""),
    terraform("workloads", "ENCRYPTION", "modules/registry/main.tf", "    kms_key         = var.kms_key_arn\n", ""),
    terraform("workloads", "SECRETS", "modules/identity/main.tf", "{ \"kms:EncryptionContext:SecretARN\" = var.secret_arns }", "{ \"kms:EncryptionContext:SecretARN\" = [\"*\"] }"),
    terraform("workloads", "IDENTITY", "modules/identity/main.tf", "\"aws:RequestTag/kubernetes-service-account\" = var.service_account", "\"aws:RequestTag/any\" = \"\""),
    terraform("workloads", "IDENTITY", "modules/registry/main.tf", "= var.github_subject\n        }", "= \"repo:someone@1/*\"\n        }"),
    terraform("workloads", "ALARMS", "modules/alarms/main.tf", "missing   = \"breaching\"", "missing   = \"notBreaching\"")
  ].freeze

  CHART = [
    chart("SECURITY", "templates/_pod.tpl", "runAsNonRoot: true", "runAsNonRoot: false"),
    chart("SECURITY", "templates/_pod.tpl", "readOnlyRootFilesystem: true", "readOnlyRootFilesystem: false"),
    chart("LIMITS", "values.yaml", "    limits: { cpu: \"1\", memory: 192Mi }\n", ""),
    chart("IMAGE", "values.schema.json", "^sha256:[0-9a-f]{64}$", "."),
    chart("PROBES", "templates/workloads.yaml", "path: /readyz", "path: /healthz"),
    chart("PROBES", "templates/workloads.yaml", "  minReadySeconds: 15\n", ""),
    chart("ROLLING", "templates/workloads.yaml", "maxUnavailable: 0", "maxUnavailable: 1"),
    chart("ROLLING", "templates/workloads.yaml", "sleep: { seconds: 10 }", "sleep: { seconds: 1 }"),
    chart("DISRUPTION", "templates/workloads.yaml", "maxUnavailable: 1\n", "maxUnavailable: 2\n"),
    chart("NETWORK", "templates/network.yaml", "  podSelector: {}\n", "  podSelector: { matchLabels: { app: none } }\n"),
    chart("NETWORK", "templates/_policies.tpl", "  ports: [{ protocol: TCP, port: 5432 }]\n", ""),
    chart("MIGRATION", "templates/_policies.tpl", "pre-install,pre-upgrade", "post-install,post-upgrade")
  ].freeze

  # Yields a copy of terraform/ and chart/ with the mistake in it.
  def self.plant(fault)
    Dir.mktmpdir("underpin-fault-") do |copy|
      folder = File.join(copy, "infra")
      FileUtils.mkdir_p([folder, File.join(copy, "appetite")])
      %w[terraform chart].each { |part| FileUtils.cp_r(File.join(Shared::INFRA, part), folder) }
      FileUtils.cp_r(File.join(Shared::INFRA, "../appetite/test"), File.join(copy, "appetite"))
      path = File.join(folder, fault.file)
      text = File.read(path)
      raise Shared::Failed, "#{fault.file} has #{text.scan(fault.from).size} times: #{fault.from}" unless text.scan(fault.from).one?

      File.write(path, text.sub(fault.from) { fault.to })
      yield folder
    end
  end
end
