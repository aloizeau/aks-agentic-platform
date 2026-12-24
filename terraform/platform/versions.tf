terraform {
  required_version = ">= 1.11.0"

  required_providers {
    azurerm    = { source = "hashicorp/azurerm", version = "~> 5.6" }
    helm       = { source = "hashicorp/helm", version = "~> 3.0" }
    kubernetes = { source = "hashicorp/kubernetes", version = "~> 2.38" }
    random     = { source = "hashicorp/random", version = "~> 3.7" }
  }

  # Its own state, apart from phase 1. Backend configured at init time:
  #   terraform init -backend-config=backend.hcl
  backend "azurerm" {}
}
