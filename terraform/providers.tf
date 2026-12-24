provider "azurerm" {
  # azurerm >= 4 requires ARM_SUBSCRIPTION_ID or this attribute.
  subscription_id = var.subscription_id

  # The state storage account is accessed with Entra ID, never with its keys.
  storage_use_azuread = true

  # Terraform registers no resource provider, so a plan has no side effect on
  # the subscription. scripts/preflight.ps1 reports the missing ones, and
  # scripts/deploy.ps1 registers them after the owner confirms.
  resource_provider_registrations = "none"

  features {
    cognitive_account {
      # Same reason as the vault below: the account name must be free again.
      purge_soft_delete_on_destroy = true
    }

    key_vault {
      # A destroyed vault must not block the next deployment under the same name.
      purge_soft_delete_on_destroy = true
    }
  }
}

# The token comes from the CLOUDFLARE_API_TOKEN environment variable, never
# from a file.
provider "cloudflare" {}

# The Kubernetes and Helm providers belong to terraform/platform, which has its
# own state.
