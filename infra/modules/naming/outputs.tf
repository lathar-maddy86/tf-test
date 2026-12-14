output "prefix" {
  description = "Name prefix: project, environment and a random suffix."
  value       = "${var.project}-${var.environment}-${random_string.suffix.result}"
}
