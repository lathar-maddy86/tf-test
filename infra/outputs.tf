output "name_prefix" {
  description = "Prefix used for generated names."
  value       = local.name_prefix
}

output "app_name" {
  description = "Generated application name."
  value       = "${local.name_prefix}-${random_pet.app.id}"
}

output "config_file" {
  description = "Path of the generated application config file."
  value       = module.app_config.filename
}

output "api_key_count" {
  description = "Number of API keys issued."
  value       = length(random_id.api_key)
}
