provider "azurerm" {
  # azurerm >= 4 requires ARM_SUBSCRIPTION_ID or this attribute.
  subscription_id = var.subscription_id

  # The state storage account is accessed with Entra ID, never with its keys.
  storage_use_azuread = true

  # The provider registers its core set of resource providers, also during a
  # plan. deploy.ps1 registers the other ones the platform needs.
  resource_provider_registrations = "core"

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

# The Kubernetes and Helm providers are configured in plan 2, once the cluster
# exists.
