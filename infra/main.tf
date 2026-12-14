module "naming" {
  source = "./modules/naming"

  project       = var.project
  environment   = var.environment
  suffix_length = 4
}

resource "time_static" "created" {}

resource "random_pet" "server" {
  length    = 2
  separator = "-"
}

# One API key per environment.
resource "random_id" "api_key" {
  count = length(var.api_key_environments)

  byte_length = 16
}

resource "null_resource" "feature_flag" {
  for_each = toset(var.feature_flags)

  triggers = {
    flag        = each.value
    environment = var.environment
  }
}

resource "local_file" "app_config" {
  filename = "${path.root}/generated/${var.environment}/app.json"
  content = jsonencode({
    name          = "${local.name_prefix}-${random_pet.server.id}"
    created_at    = time_static.created.rfc3339
    replicas      = var.replica_count
    feature_flags = sort(var.feature_flags)
    tags          = local.common_tags
  })
  file_permission = "0644"
}
