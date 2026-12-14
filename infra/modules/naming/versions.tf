terraform {
  required_version = ">= 1.7.2"

  required_providers {
    random = {
      source  = "hashicorp/random"
      version = ">= 3.6"
    }
  }
}
