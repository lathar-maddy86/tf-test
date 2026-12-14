output "filename" {
  description = "Path of the written config file."
  value       = local_file.this.filename
}

output "content_sha256" {
  description = "SHA-256 of the file content, for change detection."
  value       = local_file.this.content_sha256
}
