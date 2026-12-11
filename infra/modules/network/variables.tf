variable "name" {
  description = "Name prefix for every resource (the project name)."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}[a-z0-9]$", var.name))
    error_message = "name must be 4-32 characters of lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "cidr_block" {
  description = "IPv4 CIDR block for the VPC, between /16 and /20."
  type        = string

  validation {
    condition = (
      can(cidrhost(var.cidr_block, 0)) &&
      tonumber(try(split("/", var.cidr_block)[1], "0")) >= 16 &&
      tonumber(try(split("/", var.cidr_block)[1], "0")) <= 20
    )
    error_message = "cidr_block must be a valid IPv4 CIDR with a prefix length from /16 to /20."
  }
}

variable "azs" {
  description = "Availability zones for the subnets: 2 or 3 distinct zones. The order sets the order of the subnet ID outputs."
  type        = list(string)

  validation {
    condition     = length(var.azs) >= 2 && length(var.azs) <= 3 && length(distinct(var.azs)) == length(var.azs)
    error_message = "azs must contain 2 or 3 distinct availability zones."
  }
}

variable "nat_gateway_mode" {
  description = "\"single\" for one NAT gateway in the first AZ shared by all private subnets, or \"per_az\" for one NAT gateway per AZ."
  type        = string
  default     = "single"

  validation {
    condition     = contains(["single", "per_az"], var.nat_gateway_mode)
    error_message = "nat_gateway_mode must be \"single\" or \"per_az\"."
  }
}

variable "flow_log_retention_days" {
  description = "Days to keep VPC flow logs in CloudWatch Logs."
  type        = number
  default     = 30

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.flow_log_retention_days)
    error_message = "flow_log_retention_days must be a retention period CloudWatch Logs supports, for example 7, 30 or 90."
  }
}
