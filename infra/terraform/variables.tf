variable "name" {
  description = "Prefix of every resource, and the Kubernetes namespace."
  type        = string
  default     = "underpin"
}

variable "account_id" {
  description = "The only account this may ever run against."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "An AWS account id has twelve digits."
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "zones" {
  description = "Availability zones. Two at least: the cluster and the database standby need them."
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b"]

  validation {
    condition     = length(var.zones) >= 2
    error_message = "Name at least two zones."
  }
}

variable "admin_role_arn" {
  description = "The role of the people who may administer the cluster."
  type        = string
}

variable "admin_cidrs" {
  description = "Addresses that reach the Kubernetes API from outside. Empty: only from inside the network."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for cidr in var.admin_cidrs : tonumber(split("/", cidr)[1]) >= 24])
    error_message = "The Kubernetes API is opened to networks of 256 addresses or fewer."
  }
}

variable "github_subject" {
  description = "The `sub` claim of the one workflow run that may push images, in GitHub's immutable form."
  type        = string

  validation {
    condition     = can(regex("^repo:[^*?@/:]+@[0-9]+/[^*?@/:]+@[0-9]+:ref:refs/heads/[^*?]+$", var.github_subject))
    error_message = "Use repo:OWNER@OWNER_ID/REPO@REPO_ID:ref:refs/heads/BRANCH, without wildcards."
  }
}

variable "appetite_digest" {
  description = "Digest of the appetite image, sha256:..."
  type        = string

  validation {
    condition     = can(regex("^sha256:[0-9a-f]{64}$", var.appetite_digest))
    error_message = "Name the image by its digest. A tag can move."
  }
}

variable "monolith_digest" {
  description = "Digest of the monolith image, sha256:..."
  type        = string

  validation {
    condition     = can(regex("^sha256:[0-9a-f]{64}$", var.monolith_digest))
    error_message = "Name the image by its digest. A tag can move."
  }
}

variable "appetite_lambda_command" {
  description = "What the appetite image runs on Lambda. Its default command is the HTTP server."
  type        = list(string)
  default     = ["bundle", "exec", "aws_lambda_ric", "lambda.Appetite::Lambda.call"]
}
