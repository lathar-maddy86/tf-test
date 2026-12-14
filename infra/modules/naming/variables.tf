variable "project" {
  description = "Project name."
  type        = string
}

variable "environment" {
  description = "Environment name."
  type        = string
}

variable "suffix_length" {
  description = "Length of the random suffix that keeps names unique."
  type        = number
  default     = 4

  validation {
    condition     = var.suffix_length >= 2 && var.suffix_length <= 8
    error_message = "suffix_length must be between 2 and 8."
  }
}
