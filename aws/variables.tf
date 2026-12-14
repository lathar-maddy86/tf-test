variable "region" {
  description = "AWS region for the sandbox stack."
  type        = string
  default     = "eu-west-2"
}

variable "project" {
  description = "Project name, used in resource names."
  type        = string
  default     = "checkout"
}

variable "environment" {
  description = "Environment name."
  type        = string
  default     = "sandbox"
}

variable "instance_type" {
  description = "EC2 instance type for the app server."
  type        = string
  default     = "t3.mirco"
}
