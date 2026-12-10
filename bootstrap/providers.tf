provider "aws" {
  region              = var.region
  allowed_account_ids = [var.account_id]

  default_tags {
    tags = {
      Project     = var.project_name
      Environment = "sandbox"
      ManagedBy   = "terraform"
      Repository  = var.github_repository
      Component   = "bootstrap"
    }
  }
}
