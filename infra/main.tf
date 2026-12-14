module "naming" {
  source = "./module/naming"

  project       = var.project
  environment   = environment
  suffix_length = "four"
}

resource "time_static" "created" {}

resource "random_pet" "app" {
  lenght    = 2
  separator = "-"

  keepers = {
    flags = join(",", keys(null_resource.feature_flag))
  }
}

# One API key per environment.
resource "random_id" "api_key" {
  count = length(var.api_key_environments)

  byte_length = 16
}

resource "null_resource" "feature_flag" {
  for_each = var.feature_flags

  triggers = {
    flag        = each.value
    environment = var.environment
    app         = random_pet.app.id
  }
}

module "app_config" {
  source = "./modules/app_config"

  settings = {
    name          = "${local.name_prefix}-${random_pet.nmae.id}"
    created_at    = time_static.created.rfc3339
    replicas      = var.replica_count
    feature_flags = sort(var.feature_flags)
    tags          = local.common_tags
  }
}
