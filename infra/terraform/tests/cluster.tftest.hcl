mock_provider "aws" {
  source = "./tests/mocks"
}

run "cluster" {
  module {
    source = "./modules/cluster"
  }

  variables {
    name           = "underpin"
    kms_key_arn    = "arn:aws:kms:us-east-1:111122223333:key/platform"
    subnet_ids     = ["subnet-1", "subnet-2"]
    admin_role_arn = "arn:aws:iam::111122223333:role/admin"
    admin_cidrs    = []
  }

  assert {
    condition     = aws_eks_cluster.this.vpc_config[0].endpoint_public_access == false && aws_eks_cluster.this.vpc_config[0].endpoint_private_access
    error_message = "PUBLIC: the Kubernetes API is open although nobody asked for it."
  }

  assert {
    condition     = aws_eks_cluster.this.encryption_config[0].provider[0].key_arn == var.kms_key_arn && contains(aws_eks_cluster.this.encryption_config[0].resources, "secrets")
    error_message = "ENCRYPTION: Kubernetes secrets do not use the platform key."
  }

  assert {
    condition     = alltrue([for group in aws_cloudwatch_log_group.this : group.kms_key_id == var.kms_key_arn && group.retention_in_days > 0])
    error_message = "ENCRYPTION: a log is not encrypted with the platform key, or grows for ever."
  }

  assert {
    condition     = aws_launch_template.node.block_device_mappings[0].ebs[0].encrypted == "true"
    error_message = "ENCRYPTION: the disks of the nodes are not encrypted."
  }

  assert {
    condition     = aws_launch_template.node.metadata_options[0].http_tokens == "required" && aws_launch_template.node.metadata_options[0].http_put_response_hop_limit == 1
    error_message = "IDENTITY: a pod can take the role of its node."
  }

  assert {
    condition     = jsondecode(aws_eks_addon.network.configuration_values).enableNetworkPolicy == "true"
    error_message = "NETWORK: network policies are accepted and not enforced."
  }

  assert {
    condition     = aws_eks_cluster.this.access_config[0].authentication_mode == "API" && !aws_eks_cluster.this.access_config[0].bootstrap_cluster_creator_admin_permissions
    error_message = "IDENTITY: whoever creates the cluster stays its administrator."
  }
}
