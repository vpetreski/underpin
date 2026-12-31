variable "name" { type = string }
variable "kms_key_arn" { type = string }
variable "subnet_ids" { type = list(string) }
variable "admin_role_arn" { type = string }
variable "admin_cidrs" { type = list(string) }
variable "kubernetes_version" {
  type    = string
  default = "1.37"
}
variable "instance_types" {
  type    = list(string)
  default = ["m7g.large"]
}

resource "aws_cloudwatch_log_group" "this" {
  for_each = {
    control_plane = "/aws/eks/${var.name}/cluster"
    # The name the CloudWatch add-on writes to. Created here so that it is encrypted and does not grow for ever.
    application = "/aws/containerinsights/${var.name}/application"
  }

  name              = each.value
  retention_in_days = 30
  kms_key_id        = var.kms_key_arn
}

resource "aws_eks_cluster" "this" {
  name                          = var.name
  version                       = var.kubernetes_version
  role_arn                      = aws_iam_role.cluster.arn
  enabled_cluster_log_types     = ["api", "audit", "authenticator"]
  bootstrap_self_managed_addons = false
  deletion_protection           = true

  vpc_config {
    subnet_ids              = var.subnet_ids
    endpoint_private_access = true
    endpoint_public_access  = length(var.admin_cidrs) > 0
    public_access_cidrs     = length(var.admin_cidrs) > 0 ? var.admin_cidrs : null
  }

  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = false
  }

  encryption_config {
    resources = ["secrets"]
    provider {
      key_arn = var.kms_key_arn
    }
  }

  upgrade_policy {
    support_type = "STANDARD"
  }

  depends_on = [aws_iam_role_policy_attachment.cluster, aws_cloudwatch_log_group.this]
}

resource "aws_eks_access_entry" "admin" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = var.admin_role_arn
}

resource "aws_eks_access_policy_association" "admin" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = aws_eks_access_entry.admin.principal_arn
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }
}

resource "aws_launch_template" "node" {
  name_prefix = "${var.name}-node-"

  # One network hop: a pod cannot reach the metadata service and take the node's role.
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      encrypted   = true
      volume_type = "gp3"
      volume_size = 40
    }
  }
}

resource "aws_eks_node_group" "this" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "default"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = var.subnet_ids
  ami_type        = "AL2023_ARM_64_STANDARD"
  instance_types  = var.instance_types

  scaling_config {
    min_size     = 2
    desired_size = 2
    max_size     = 4
  }

  update_config {
    max_unavailable = 1
  }

  launch_template {
    id      = aws_launch_template.node.id
    version = aws_launch_template.node.latest_version
  }

  # Nodes need the network add-on to become ready.
  depends_on = [aws_iam_role_policy_attachment.node, aws_eks_addon.network]
}

# Without this setting EKS accepts network policies and enforces none.
resource "aws_eks_addon" "network" {
  cluster_name         = aws_eks_cluster.this.name
  addon_name           = "vpc-cni"
  configuration_values = jsonencode({ enableNetworkPolicy = "true" })

  pod_identity_association {
    role_arn        = aws_iam_role.addon["aws-node"].arn
    service_account = "aws-node"
  }
}

resource "aws_eks_addon" "this" {
  for_each = {
    "coredns"                = null
    "kube-proxy"             = null
    "eks-pod-identity-agent" = null
    # Pods read their secrets as environment variables, so the driver also keeps them as Kubernetes secrets while a pod uses them.
    "aws-secrets-store-csi-driver-provider" = jsonencode({ "secrets-store-csi-driver" = { syncSecret = { enabled = true } } })
  }

  cluster_name         = aws_eks_cluster.this.name
  addon_name           = each.key
  configuration_values = each.value
  depends_on           = [aws_eks_node_group.this]
}

resource "aws_eks_addon" "logs" {
  cluster_name = aws_eks_cluster.this.name
  addon_name   = "amazon-cloudwatch-observability"

  pod_identity_association {
    role_arn        = aws_iam_role.addon["cloudwatch-agent"].arn
    service_account = "cloudwatch-agent"
  }

  depends_on = [aws_eks_node_group.this, aws_eks_addon.this]
}

output "name" { value = aws_eks_cluster.this.name }
output "security_group_id" { value = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id }
output "application_log_group_name" { value = aws_cloudwatch_log_group.this["application"].name }
