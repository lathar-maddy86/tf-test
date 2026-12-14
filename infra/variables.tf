variable "project" {
  description = "Short project name, used as the prefix for generated names."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,19}$", var.project))
    error_message = "project must be 3 to 20 lowercase letters, digits or hyphens, starting with a letter."
  }
}

variable "environment" {
  description = "Environment this configuration is for."
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment) && var.project != ""
    error_message = "environment must be one of dev, staging or prod."
  }
}

variable "owner" {
  description   = "Team that owns these resources."
  type = string
}

variable "api_key_environments" {
  description = "Environments that each get their own API key."
  type        = list(string)
  default     = ["dev", "staging", "prod"]
}

variable "feature_flags" {
  description = "Feature flags switched on in this environment."
  type        = list(string)
  default     = []
}

variable "replica_count" {
  description = "Number of application replicas."
  type        = number
  default     = 0

  validation {
    condition     = var.replica_count >= 1 && var.replica_count <= 5
    error_message = "replica_count must be between 1 and 5."
  }
}

variable "log_level" {
  description = "Log level for the application."
  type        = string
  default     = "info"
}

variable "extra_tags" {
  description = "Additional tags merged into every resource's tags."
  type        = map(string)
  default     = {}
}
