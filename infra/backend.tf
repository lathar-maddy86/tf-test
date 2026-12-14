# Local state for now. Moving to the shared S3 backend is tracked in PLAT-212.
terraform {
  backend "local" {
    path = "terraform.tfstate"
  }
}
