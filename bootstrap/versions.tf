terraform {
  required_version = ">= 1.12"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # The first apply uses local state. Afterwards, copy backend.tf.example to
  # backend.tf and migrate the state into the new bucket: see README.md.
}
