# The identity of one workload, the function, the registry with its CI role, and the alarms.
mock_provider "aws" {
  source = "./tests/mocks"
}

variables {
  name        = "underpin"
  kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/platform"
}

run "identity" {
  module {
    source = "./modules/identity"
  }

  variables {
    name            = "underpin-web"
    cluster_name    = "underpin"
    namespace       = "underpin"
    service_account = "web"
    secret_arns     = ["arn:aws:secretsmanager:us-east-1:111122223333:secret:app-BBBBBB"]
    function_arns   = []
  }

  assert {
    condition = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Condition.StringEquals == {
      "aws:RequestTag/eks-cluster-name"           = "underpin"
      "aws:RequestTag/kubernetes-namespace"       = "underpin"
      "aws:RequestTag/kubernetes-service-account" = "web"
    }
    error_message = "IDENTITY: another pod can take this role."
  }

  assert {
    condition = alltrue([
      for statement in jsondecode(aws_iam_role_policy.this.policy).Statement :
      jsonencode(statement.Condition.StringEquals["kms:EncryptionContext:SecretARN"]) == jsonencode(var.secret_arns)
      if contains(statement.Action, "kms:Decrypt")
    ])
    error_message = "SECRETS: the role can decrypt more than its own secrets."
  }
}

run "function" {
  module {
    source = "./modules/function"
  }

  variables {
    image_uri = "111122223333.dkr.ecr.us-east-1.amazonaws.com/underpin/appetite@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    command   = ["bundle", "exec", "aws_lambda_ric", "lambda.Appetite::Lambda.call"]
  }

  assert {
    condition     = aws_lambda_function.this.image_config[0].command == var.command && aws_lambda_function.this.package_type == "Image"
    error_message = "FUNCTION: Lambda would start the HTTP server of the image."
  }

  assert {
    condition     = aws_cloudwatch_log_group.this.kms_key_id == var.kms_key_arn
    error_message = "ENCRYPTION: the log of the function is not encrypted with the platform key."
  }

  assert {
    condition     = aws_lambda_alias.live.function_version == aws_lambda_function.this.version && aws_lambda_function.this.publish
    error_message = "FUNCTION: the alias does not name one fixed version."
  }

  assert {
    condition     = aws_lambda_function_url.live.authorization_type == "AWS_IAM"
    error_message = "PUBLIC: anybody on the internet can ask the function."
  }
}

run "function_refuses_a_tag" {
  command = plan

  module {
    source = "./modules/function"
  }

  variables {
    image_uri = "111122223333.dkr.ecr.us-east-1.amazonaws.com/underpin/appetite:latest"
    command   = ["bundle", "exec", "aws_lambda_ric", "lambda.Appetite::Lambda.call"]
  }

  expect_failures = [var.image_uri]
}

run "registry" {
  module {
    source = "./modules/registry"
  }

  variables {
    repositories        = ["appetite", "monolith"]
    github_subject      = "repo:someone@1/underpin@2:ref:refs/heads/main"
    lambda_function_arn = "arn:aws:lambda:us-east-1:111122223333:function:underpin-appetite"
  }

  assert {
    condition     = alltrue([for repository in aws_ecr_repository.this : repository.image_tag_mutability == "IMMUTABLE"])
    error_message = "IMAGE: a tag can be moved to another image."
  }

  assert {
    condition     = alltrue([for repository in aws_ecr_repository.this : repository.encryption_configuration[0].kms_key == var.kms_key_arn])
    error_message = "ENCRYPTION: images are not encrypted with the platform key."
  }

  assert {
    condition = jsondecode(aws_iam_role.ci.assume_role_policy).Statement[0].Condition == {
      StringEquals = {
        "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
        "token.actions.githubusercontent.com:sub" = "repo:someone@1/underpin@2:ref:refs/heads/main"
      }
    }
    error_message = "IDENTITY: another repository or branch can push images."
  }
}

run "alarms" {
  module {
    source = "./modules/alarms"
  }

  variables {
    log_group_name = "/aws/containerinsights/underpin/application"
    function_name  = "underpin-appetite"
  }

  assert {
    condition     = toset(keys(aws_cloudwatch_metric_alarm.event)) == toset(["different", "failed", "switch-back", "switch-unproved", "switch-silent"])
    error_message = "ALARMS: an event of the move has no alarm."
  }

  assert {
    condition = alltrue([
      for alarm in concat(values(aws_cloudwatch_metric_alarm.event), values(aws_cloudwatch_metric_alarm.function)) : contains(alarm.alarm_actions, aws_sns_topic.this.arn)
    ])
    error_message = "ALARMS: an alarm tells nobody."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.event["different"].threshold == 1 && aws_cloudwatch_metric_alarm.event["switch-silent"].treat_missing_data == "breaching"
    error_message = "ALARMS: one different answer, or silence, wakes nobody."
  }

  assert {
    condition     = aws_sns_topic.this.kms_master_key_id == var.kms_key_arn
    error_message = "ENCRYPTION: alarm messages are not encrypted with the platform key."
  }
}
