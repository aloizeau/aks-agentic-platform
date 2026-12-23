terraform {
  required_version = ">= 1.11.0"

  required_providers {
    azurerm    = { source = "hashicorp/azurerm", version = "~> 5.6" }
    azuread    = { source = "hashicorp/azuread", version = "~> 3.9" }
    azapi      = { source = "Azure/azapi", version = "~> 2.12" }
    kubernetes = { source = "hashicorp/kubernetes", version = "~> 2.38" }
    helm       = { source = "hashicorp/helm", version = "~> 3.0" }
    random     = { source = "hashicorp/random", version = "~> 3.7" }
    time       = { source = "hashicorp/time", version = "~> 0.14" }
    cloudflare = { source = "cloudflare/cloudflare", version = "~> 5.25" }
  }

  # Backend configured at init time:
  #   terraform init -backend-config=backend.hcl
  backend "azurerm" {}
}
