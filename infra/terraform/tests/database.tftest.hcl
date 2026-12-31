mock_provider "aws" {
  source = "./tests/mocks"
}

run "database" {
  module {
    source = "./modules/database"
  }

  variables {
    name                       = "underpin"
    kms_key_arn                = "arn:aws:kms:us-east-1:111122223333:key/platform"
    vpc_id                     = "vpc-1"
    subnet_ids                 = ["subnet-1", "subnet-2"]
    allowed_security_group_ids = { cluster = "sg-1" }
  }

  assert {
    condition     = aws_db_instance.this.publicly_accessible == false
    error_message = "PUBLIC: the database has a public address."
  }

  assert {
    condition = alltrue([
      for rule in aws_vpc_security_group_ingress_rule.postgres :
      rule.referenced_security_group_id == "sg-1" && rule.cidr_ipv4 == null && rule.cidr_ipv6 == null && rule.from_port == 5432 && rule.to_port == 5432
    ])
    error_message = "PUBLIC: the database accepts more than PostgreSQL from the cluster."
  }

  assert {
    condition     = aws_db_instance.this.storage_encrypted && aws_db_instance.this.kms_key_id == var.kms_key_arn && aws_db_instance.this.performance_insights_kms_key_id == var.kms_key_arn
    error_message = "ENCRYPTION: the database is not encrypted with the platform key."
  }

  assert {
    condition     = aws_db_instance.this.manage_master_user_password && aws_db_instance.this.password == null && aws_db_instance.this.master_user_secret_kms_key_id == var.kms_key_arn
    error_message = "SECRETS: the owner's password passes through Terraform."
  }

  assert {
    condition     = [for parameter in aws_db_parameter_group.this.parameter : parameter.value if parameter.name == "rds.force_ssl"] == ["1"]
    error_message = "ENCRYPTION: the database accepts connections in the clear."
  }

  assert {
    condition     = aws_db_instance.this.multi_az && aws_db_instance.this.deletion_protection && !aws_db_instance.this.skip_final_snapshot && aws_db_instance.this.backup_retention_period >= 7
    error_message = "LOSS: the database can be lost by one mistake or one zone."
  }
}
