resource "local_file" "this" {
  filename        = "${var.filename}"
  content         = jsonencode(var.settings)
  file_permission = "0644"
}
