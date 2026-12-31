# The AWS identity of one workload: a role that only its own Kubernetes service account can take, through EKS Pod Identity.
variable "name" { type = string }
variable "cluster_name" { type = string }
variable "namespace" { type = string }
variable "service_account" { type = string }
variable "secret_arns" { type = list(string) }
variable "kms_key_arn" { type = string }
variable "function_arns" { type = list(string) }

resource "aws_iam_role" "this" {
  name = var.name

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "pods.eks.amazonaws.com" }
      Action    = ["sts:AssumeRole", "sts:TagSession"]
      Condition = {
        StringEquals = {
          "aws:RequestTag/eks-cluster-name"           = var.cluster_name
          "aws:RequestTag/kubernetes-namespace"       = var.namespace
          "aws:RequestTag/kubernetes-service-account" = var.service_account
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "this" {
  name = "workload"
  role = aws_iam_role.this.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid      = "ReadOwnSecrets"
          Effect   = "Allow"
          Action   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
          Resource = var.secret_arns
        },
        {
          Sid       = "DecryptOwnSecrets"
          Effect    = "Allow"
          Action    = ["kms:Decrypt"]
          Resource  = [var.kms_key_arn]
          Condition = { StringEquals = { "kms:EncryptionContext:SecretARN" = var.secret_arns } }
        },
      ],
      # AWS wants both for a function URL. The second one is held to calls that came through the URL.
      flatten([for arn in var.function_arns : [
        {
          Sid       = "AskAppetite"
          Effect    = "Allow"
          Action    = ["lambda:InvokeFunctionUrl"]
          Resource  = [arn]
          Condition = { StringEquals = { "lambda:FunctionUrlAuthType" = "AWS_IAM" } }
        },
        {
          Sid       = "AskAppetiteThroughTheUrl"
          Effect    = "Allow"
          Action    = ["lambda:InvokeFunction"]
          Resource  = [arn]
          Condition = { Bool = { "lambda:InvokedViaFunctionUrl" = "true" } }
        },
      ]]),
    )
  })
}

resource "aws_eks_pod_identity_association" "this" {
  cluster_name    = var.cluster_name
  namespace       = var.namespace
  service_account = var.service_account
  role_arn        = aws_iam_role.this.arn
}

output "policy" { value = aws_iam_role_policy.this.policy }
output "service_account" { value = aws_eks_pod_identity_association.this.service_account }
