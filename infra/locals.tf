variable "owner" {
  description = "Owning team, added to tags."
  type        = string
}

locals {
  name_prefix = module.naming.name

  common_tags = merge(
    {
      project     = var.project
      environment = var.environment
      owner       = var.owner
      managed_by  = "terraform"
    },
    var.extra_tags,
  )

  legacy_prefix = "${var.project}-${var.environment}"
}
