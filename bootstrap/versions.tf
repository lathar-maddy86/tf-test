terraform {
  required_version = ">= 1.12"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # First apply uses local state. Afterwards, migrate it into the new bucket:
  # see "Migrate the bootstrap state" in the README.
}
