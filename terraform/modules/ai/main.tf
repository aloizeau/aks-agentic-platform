terraform {
  required_version = ">= 1.11.0"

  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 5.6" }
  }
}

# Microsoft Foundry: an AIServices cognitive account and its project. The
# azurerm_ai_foundry resource is for the legacy hub-based projects.
resource "azurerm_cognitive_account" "foundry" {
  name                = "fdy-${var.base}"
  location            = var.location
  resource_group_name = var.resource_group_name
  kind                = "AIServices"
  sku_name            = "S0"

  # Mandatory for Entra ID token-based authentication.
  custom_subdomain_name = "fdy-${var.base}"

  # Enables Foundry projects on this account.
  project_management_enabled = true

  # No API keys at all: callers present an Entra ID token.
  local_auth_enabled = false

  public_network_access_enabled = true

  identity { type = "SystemAssigned" }

  tags = var.tags
}

resource "azurerm_cognitive_account_project" "main" {
  name                 = "proj-${var.base}"
  cognitive_account_id = azurerm_cognitive_account.foundry.id
  location             = var.location
  tags                 = var.tags

  identity { type = "SystemAssigned" }
}

# The deployment name is the map key, equal to the alias, so that the gateway
# has no model name to rewrite. Foundry's default content filters apply.
resource "azurerm_cognitive_deployment" "models" {
  for_each = { for k, v in var.model_deployments : k => v if v.enabled }

  name                 = each.key
  cognitive_account_id = azurerm_cognitive_account.foundry.id

  sku {
    name     = each.value.sku_name
    capacity = each.value.capacity # thousands of tokens per minute
  }

  model {
    format  = each.value.model_format
    name    = each.value.model_name
    version = each.value.model_version
  }

  # A conference demo must not wake up on a model version it has never seen.
  version_upgrade_option = "NoAutoUpgrade"
}

resource "azurerm_monitor_diagnostic_setting" "foundry" {
  name                       = "diag-foundry"
  target_resource_id         = azurerm_cognitive_account.foundry.id
  log_analytics_workspace_id = var.log_analytics_id

  enabled_log { category_group = "audit" }
  enabled_metric { category = "AllMetrics" }
}
