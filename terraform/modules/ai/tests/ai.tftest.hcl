# Plan only, against a mocked provider: no Azure access. Computed attributes are
# unknown at plan time, so every assertion is on a configured value.
mock_provider "azurerm" {}

variables {
  base                = "agtevt"
  location            = "swedencentral"
  resource_group_name = "rg-agtevt"
  tags                = { event = "paris-2027-02" }
  log_analytics_id    = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt/providers/Microsoft.OperationalInsights/workspaces/log-agtevt"

  model_deployments = {
    "gpt-high"   = { alias = "gpt-high", model_name = "gpt-6-sol", model_version = "2026-09-22", sku_name = "GlobalStandard", capacity = 50 }
    "gpt-medium" = { alias = "gpt-medium", model_name = "gpt-6.1-terra", model_version = "2026-10-26", sku_name = "DataZoneStandard", capacity = 50 }
    "gpt-light"  = { alias = "gpt-light", model_name = "gpt-6-luna", model_version = "2026-09-22", sku_name = "DataZoneStandard", capacity = 50 }
  }
}

run "foundry_defaults" {
  command = plan

  assert {
    condition     = azurerm_cognitive_account.foundry.name == "fdy-agtevt" && azurerm_cognitive_account.foundry.custom_subdomain_name == "fdy-agtevt" && azurerm_cognitive_account.foundry.kind == "AIServices"
    error_message = "The Foundry account must be fdy-<base>, of kind AIServices, with a custom subdomain."
  }
  assert {
    condition     = azurerm_cognitive_account.foundry.local_auth_enabled == false
    error_message = "API keys must be disabled."
  }
  assert {
    condition     = azurerm_cognitive_account.foundry.project_management_enabled && azurerm_cognitive_account_project.main.name == "proj-agtevt"
    error_message = "The account must host the project proj-<base>."
  }
  assert {
    condition     = sort([for d in azurerm_cognitive_deployment.models : d.name]) == tolist(["gpt-high", "gpt-light", "gpt-medium"])
    error_message = "The three deployments must be named after their keys."
  }
  assert {
    condition = (
      azurerm_cognitive_deployment.models["gpt-high"].model[0].name == "gpt-6-sol" &&
      azurerm_cognitive_deployment.models["gpt-high"].model[0].version == "2026-09-22" &&
      azurerm_cognitive_deployment.models["gpt-high"].model[0].format == "OpenAI" &&
      azurerm_cognitive_deployment.models["gpt-high"].sku[0].name == "GlobalStandard" &&
      azurerm_cognitive_deployment.models["gpt-high"].sku[0].capacity == 50
    )
    error_message = "A deployment must carry the model, version, SKU and capacity of its entry."
  }
  assert {
    condition     = alltrue([for d in azurerm_cognitive_deployment.models : d.version_upgrade_option == "NoAutoUpgrade"])
    error_message = "Model versions must never be upgraded automatically."
  }
  assert {
    condition     = azurerm_monitor_diagnostic_setting.foundry.log_analytics_workspace_id == var.log_analytics_id && one(azurerm_monitor_diagnostic_setting.foundry.enabled_log[*].category_group) == "audit"
    error_message = "Audit logs must be sent to Log Analytics."
  }
  assert {
    condition     = output.foundry_account_name == "fdy-agtevt" && output.foundry_project_name == "proj-agtevt"
    error_message = "The account and project names must be exposed."
  }
  assert {
    condition     = output.models["gpt-medium"] == { deployment = "gpt-medium", model_name = "gpt-6.1-terra", sku_name = "DataZoneStandard" }
    error_message = "models must map each alias to its deployment, model and SKU."
  }
}

# Quota fallback: only the model name and version change, the aliases do not.
run "gpt_5_6_fallback" {
  command = plan

  variables {
    model_deployments = {
      "gpt-high"   = { alias = "gpt-high", model_name = "gpt-5.6-sol", model_version = "2026-07-09", sku_name = "GlobalStandard", capacity = 50 }
      "gpt-medium" = { alias = "gpt-medium", model_name = "gpt-5.6-terra", model_version = "2026-07-09", sku_name = "DataZoneStandard", capacity = 50 }
      "gpt-light"  = { alias = "gpt-light", model_name = "gpt-5.6-luna", model_version = "2026-07-09", sku_name = "DataZoneStandard", capacity = 50 }
    }
  }

  assert {
    condition     = sort(keys(output.models)) == tolist(["gpt-high", "gpt-light", "gpt-medium"])
    error_message = "The fallback must keep the same aliases."
  }
  assert {
    condition     = output.models["gpt-high"].model_name == "gpt-5.6-sol" && azurerm_cognitive_deployment.models["gpt-high"].model[0].version == "2026-07-09"
    error_message = "The fallback must deploy the gpt-5.6 models."
  }
}

run "disabled_entry" {
  command = plan

  variables {
    model_deployments = {
      "gpt-high"  = { alias = "gpt-high", model_name = "gpt-6-sol", model_version = "2026-09-22", sku_name = "GlobalStandard", capacity = 50, enabled = false }
      "gpt-light" = { alias = "gpt-light", model_name = "gpt-6-luna", model_version = "2026-09-22", sku_name = "DataZoneStandard", capacity = 50 }
    }
  }

  assert {
    condition     = tolist(keys(output.models)) == tolist(["gpt-light"]) && length(azurerm_cognitive_deployment.models) == 1
    error_message = "A disabled entry must be neither deployed nor listed."
  }
}

run "duplicate_alias" {
  command = plan

  variables {
    model_deployments = {
      "gpt-high"   = { alias = "gpt-high", model_name = "gpt-6-sol", model_version = "2026-09-22", sku_name = "GlobalStandard", capacity = 50 }
      "gpt-medium" = { alias = "gpt-high", model_name = "gpt-6.1-terra", model_version = "2026-10-26", sku_name = "DataZoneStandard", capacity = 50 }
    }
  }

  expect_failures = [var.model_deployments]
}
