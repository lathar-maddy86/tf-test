variable "account_id" {
  description = "AWS account ID this stack may be deployed to. The provider refuses any other account."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be a 12-digit AWS account ID."
  }
}

variable "region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "eu-west-2"

  validation {
    condition     = can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]$", var.region))
    error_message = "region must look like an AWS region name, for example eu-west-2."
  }
}

variable "project_name" {
  description = "Prefix for every resource name. Must match the bootstrap project_name, because the apply role may only manage IAM roles with this prefix."
  type        = string
  default     = "pairing-demo"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,22}[a-z0-9]$", var.project_name))
    error_message = "project_name must be 4-24 characters of lowercase letters, digits and hyphens, starting with a letter (load balancer names are limited to 32 characters)."
  }
}

variable "github_repository" {
  description = "GitHub repository that manages this stack, as OWNER/REPO. Used for the Repository tag."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must be in the form OWNER/REPO."
  }
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC."
  type        = string
  default     = "10.20.0.0/16"
}

variable "azs" {
  description = "Availability zones to spread the subnets across (2 or 3)."
  type        = list(string)
  default     = ["eu-west-2a", "eu-west-2b"]
}

variable "nat_gateway_mode" {
  description = "\"single\" for one shared NAT gateway (cheaper) or \"per_az\" for one per availability zone."
  type        = string
  default     = "single"
}

variable "allowed_cidrs" {
  description = "IPv4 CIDR blocks allowed to reach the load balancer."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "instance_type" {
  description = "EC2 instance type for the web server."
  type        = string
  default     = "t2.micro"
}

variable "certificate_arn" {
  description = "ACM certificate ARN for an HTTPS listener. Leave null for HTTP only."
  type        = string
  default     = null
}
