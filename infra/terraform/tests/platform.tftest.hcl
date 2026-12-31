# The whole configuration at once: who may do what, and what the chart is told.
mock_provider "aws" {
  source = "./tests/mocks"
}

override_resource {
  target = aws_secretsmanager_secret.this["app"]
  values = { arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:app-AAAAAA" }
}

override_resource {
  target = aws_secretsmanager_secret.this["owner"]
  values = { arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:owner-AAAAAA" }
}

override_resource {
  target = aws_secretsmanager_secret.this["rails"]
  values = { arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:rails-AAAAAA" }
}

override_resource {
  target = aws_secretsmanager_secret.this["tokens"]
  values = { arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:tokens-AAAAAA" }
}

variables {
  account_id      = "111122223333"
  admin_role_arn  = "arn:aws:iam::111122223333:role/admin"
  github_subject  = "repo:someone@1/underpin@2:ref:refs/heads/main"
  appetite_digest = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  monolith_digest = "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
}

run "least_privilege" {
  # The one statement AWS allows no narrower form of.
  assert {
    condition = alltrue(flatten([
      for policy in concat([for identity in module.identity : identity.policy], [module.appetite.policy, module.registry.policy]) : [
        for statement in jsondecode(policy).Statement :
        statement.Effect == "Allow" && !can(statement.NotAction) && !can(statement.NotResource) && (
          jsonencode(statement.Action) == jsonencode(["ecr:GetAuthorizationToken"]) ||
          !strcontains(jsonencode(statement.Action), "*") && !contains(flatten([statement.Resource]), "*")
        )
      ]
    ]))
    error_message = "WILDCARD: a role may do everything, or may do it to everything."
  }

  assert {
    condition = {
      for workload, identity in module.identity : workload => sort(flatten([
        for statement in jsondecode(identity.policy).Statement : [for arn in statement.Resource : split(":", arn)[6]]
        if anytrue([for action in statement.Action : startswith(action, "secretsmanager:")])
      ]))
      } == {
      web     = tolist(["app-AAAAAA", "rails-AAAAAA", "tokens-AAAAAA"])
      jobs    = tolist(["app-AAAAAA", "rails-AAAAAA"])
      migrate = tolist(["owner-AAAAAA", "rails-AAAAAA"])
    }
    error_message = "SECRETS: a workload can read a secret that is not its own, or cannot read one it needs."
  }

  assert {
    condition = alltrue([
      for policy in [module.appetite.policy, module.registry.policy] : !strcontains(policy, "secretsmanager") && !strcontains(policy, "kms:")
    ])
    error_message = "SECRETS: the appetite function or the CI role can read a secret."
  }

  assert {
    condition     = alltrue([for secret in aws_secretsmanager_secret.this : secret.kms_key_id == aws_kms_key.this.arn]) && aws_kms_key.this.enable_key_rotation
    error_message = "ENCRYPTION: a secret does not use the platform key, or the key is never rotated."
  }
}

run "chart_and_configuration_agree" {
  # The start command on Lambda is the one that the image's own test runs in the emulator.
  assert {
    condition     = strcontains(file("../../appetite/test/image_check.rb"), "start(${join(", ", formatlist("\"%s\"", var.appetite_lambda_command))}, image: EMULATED")
    error_message = "FUNCTION: nobody has tried this start command."
  }

  # The chart is tested with this same file, so the two cannot drift apart.
  assert {
    condition     = output.helm_values == yamlencode(yamldecode(file("../chart/ci/eks.yaml")))
    error_message = "CHART: infra/chart/ci/eks.yaml is not what `terraform output helm_values` prints."
  }

  # A pod identity with a wrong service account name gives no error, only a pod without permissions.
  assert {
    condition = alltrue([
      for workload, identity in module.identity : identity.service_account == workload && can(yamldecode(file("../chart/values.yaml"))[workload])
    ])
    error_message = "CHART: an AWS identity belongs to a service account the chart does not make."
  }
}

run "refuses_images_by_tag" {
  command = plan

  variables {
    appetite_digest = "latest"
    monolith_digest = "sha256:1234"
  }

  expect_failures = [var.appetite_digest, var.monolith_digest]
}

run "refuses_any_branch" {
  command = plan

  variables {
    github_subject = "repo:someone@1/underpin@2:*"
  }

  expect_failures = [var.github_subject]
}

run "refuses_an_open_kubernetes_api" {
  command = plan

  variables {
    admin_cidrs = ["0.0.0.0/0"]
  }

  expect_failures = [var.admin_cidrs]
}
