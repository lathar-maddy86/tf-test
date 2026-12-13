variable "account_id" {
  description = "AWS account ID to bootstrap. The provider refuses to run against any other account."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be a 12-digit AWS account ID."
  }
}

variable "region" {
  description = "AWS region for the state bucket and the stack."
  type        = string
  default     = "eu-west-2"

  validation {
    condition     = can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]$", var.region))
    error_message = "region must look like an AWS region name, for example eu-west-2."
  }
}

variable "project_name" {
  description = "Prefix for every resource name and IAM role."
  type        = string
  default     = "pairing-demo"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}[a-z0-9]$", var.project_name))
    error_message = "project_name must be 4-32 characters of lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "github_repository" {
  description = "GitHub repository allowed to assume the CI roles, as OWNER/REPO. Must match exactly."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must be in the form OWNER/REPO."
  }
}

variable "github_ids" {
  description = "Numeric GitHub IDs of the owner and repository. GitHub now sends OIDC subjects as repo:OWNER@OWNER_ID/REPO@REPO_ID:..., so the trust policies must include them. Leave null only for the older repo:OWNER/REPO:... format. Find them with: curl -s https://api.github.com/repos/OWNER/REPO (owner.id and id)."
  type = object({
    owner      = string
    repository = string
  })
  default = null

  validation {
    condition     = var.github_ids == null || (can(regex("^[0-9]+$", var.github_ids.owner)) && can(regex("^[0-9]+$", var.github_ids.repository)))
    error_message = "github_ids.owner and github_ids.repository must be numeric GitHub IDs."
  }
}

variable "existing_oidc_provider_arn" {
  description = "ARN of an existing GitHub OIDC provider in this account. When set, it is reused instead of creating one (an account can only have one per URL)."
  type        = string
  default     = null

  validation {
    condition     = var.existing_oidc_provider_arn == null || can(regex("^arn:aws:iam::[0-9]{12}:oidc-provider/token\\.actions\\.githubusercontent\\.com$", var.existing_oidc_provider_arn))
    error_message = "existing_oidc_provider_arn must be the ARN of the token.actions.githubusercontent.com OIDC provider."
  }
}

variable "state_key" {
  description = "Object key of the infra stack's state file in the state bucket. Must match the key in infra/backend.tf."
  type        = string
  default     = "infra/terraform.tfstate"

  validation {
    condition     = endswith(var.state_key, ".tfstate")
    error_message = "state_key must end in .tfstate."
  }
}

variable "production_environment" {
  description = "Name of the GitHub Environment whose jobs may assume the apply role."
  type        = string
  default     = "production"
}
