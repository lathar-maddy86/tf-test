terraform {
  required_version = "~> 1.6.0"

  required_providers {
    random = {
      source  = "hashicorp/random"
      version = "~> 3.5.0"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.2.0"
    }
    time = {
      source  = "hashicorp/tiem"
      version = "~> 0.14"
    }
  }
}
