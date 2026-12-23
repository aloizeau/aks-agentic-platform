# Plan only, against a mocked provider: no Azure access. random is not mocked:
# it runs locally and its values are ephemeral. time is mocked: no real waiting.
mock_provider "azurerm" {}
mock_provider "time" {}

# Azure IDs are computed, so unknown at plan: give them their real shape, so that
# the scopes of the role assignments can be asserted.
override_resource {
  target          = azurerm_key_vault.this
  override_during = plan
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt/providers/Microsoft.KeyVault/vaults/kv-agtevt"
  }
}
override_resource {
  target          = azurerm_role_assignment.deployer
  override_during = plan
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt/providers/Microsoft.KeyVault/vaults/kv-agtevt/providers/Microsoft.Authorization/roleAssignments/55555555-5555-5555-5555-555555555555"
  }
}
override_resource {
  target          = azurerm_key_vault_secret.generated["pg-kagent-owner"]
  override_during = plan
  values = {
    resource_versionless_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt/providers/Microsoft.KeyVault/vaults/kv-agtevt/secrets/pg-kagent-owner"
  }
}
override_resource {
  target          = azurerm_key_vault_secret.external["librechat-oidc-client-secret"]
  override_during = plan
  values = {
    resource_versionless_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt/providers/Microsoft.KeyVault/vaults/kv-agtevt/secrets/librechat-oidc-client-secret"
  }
}
override_resource {
  target          = azurerm_key_vault_secret.placeholder["scaleway-api-key"]
  override_during = plan
  values = {
    resource_versionless_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt/providers/Microsoft.KeyVault/vaults/kv-agtevt/secrets/scaleway-api-key"
  }
}

variables {
  base                = "agtevt"
  location            = "swedencentral"
  resource_group_name = "rg-agtevt"
  tags                = { event = "paris-2027-02" }
  subscription_id     = "00000000-0000-0000-0000-000000000000"
  tenant_id           = "11111111-1111-1111-1111-111111111111"
  deployer_object_id  = "22222222-2222-2222-2222-222222222222"
  role_ids = {
    key_vault_secrets_user    = "4633458b-17de-408a-b874-0445c86b69e6"
    key_vault_secrets_officer = "b86a8fe4-44ce-4948-aee5-eccb2c155cd7"
  }

  generated_secrets = {
    "pg-kagent-owner"     = {}
    "librechat-creds-key" = { hex = true, length = 64 }
  }
  external_secrets    = { "librechat-oidc-client-secret" = "not-a-real-secret" }
  placeholder_secrets = ["scaleway-api-key"]
  readers = {
    kagent = {
      principal_id = "33333333-3333-3333-3333-333333333333"
      secrets      = ["pg-kagent-owner", "scaleway-api-key"]
    }
    librechat = {
      principal_id = "44444444-4444-4444-4444-444444444444"
      secrets      = ["librechat-oidc-client-secret"]
    }
  }
}

run "vault" {
  command = plan

  assert {
    condition = (
      azurerm_key_vault.this.name == "kv-agtevt" &&
      azurerm_key_vault.this.sku_name == "standard" &&
      azurerm_key_vault.this.tenant_id == var.tenant_id
    )
    error_message = "The vault must be kv-<base>, standard SKU, in the given tenant."
  }
  assert {
    condition = (
      azurerm_key_vault.this.rbac_authorization_enabled == true &&
      azurerm_key_vault.this.purge_protection_enabled == false &&
      azurerm_key_vault.this.soft_delete_retention_days == 7 &&
      azurerm_key_vault.this.public_network_access_enabled == true
    )
    error_message = "RBAC mode, no purge protection (redeployment), 7 days of soft delete, public access."
  }
  assert {
    condition = (
      azurerm_role_assignment.deployer.scope == azurerm_key_vault.this.id &&
      azurerm_role_assignment.deployer.principal_id == var.deployer_object_id &&
      azurerm_role_assignment.deployer.role_definition_id == "/subscriptions/${var.subscription_id}/providers/Microsoft.Authorization/roleDefinitions/${var.role_ids.key_vault_secrets_officer}"
    )
    error_message = "The deployer must be Key Vault Secrets Officer on the vault."
  }
}

# The secrets' depends_on cannot be asserted: only the wait itself and what
# triggers it are visible to a test.
run "secrets_wait_for_rbac_propagation" {
  command = plan

  assert {
    condition     = time_sleep.deployer_rbac.create_duration == "90s"
    error_message = "Secrets must be written 90 s after the Officer assignment, for RBAC to propagate."
  }
  assert {
    condition = (
      length(time_sleep.deployer_rbac.triggers) == 1 &&
      time_sleep.deployer_rbac.triggers["officer_assignment_id"] == azurerm_role_assignment.deployer.id
    )
    error_message = "The wait must happen again only when the Officer assignment is created or replaced."
  }
}

run "one_assignment_per_secret" {
  command = plan

  assert {
    condition = toset([
      for a in azurerm_role_assignment.reader : "${a.principal_id} ${a.scope}"
      ]) == toset([
      "33333333-3333-3333-3333-333333333333 ${azurerm_key_vault.this.id}/secrets/pg-kagent-owner",
      "33333333-3333-3333-3333-333333333333 ${azurerm_key_vault.this.id}/secrets/scaleway-api-key",
      "44444444-4444-4444-4444-444444444444 ${azurerm_key_vault.this.id}/secrets/librechat-oidc-client-secret",
    ])
    error_message = "Each reader must get exactly one assignment per listed secret, scoped to that secret."
  }
  assert {
    condition     = length(azurerm_role_assignment.reader) == 3 && alltrue([for a in azurerm_role_assignment.reader : a.scope != azurerm_key_vault.this.id])
    error_message = "No reader may be assigned at the vault scope."
  }
  assert {
    condition = alltrue([
      for a in azurerm_role_assignment.reader :
      a.role_definition_id == "/subscriptions/${var.subscription_id}/providers/Microsoft.Authorization/roleDefinitions/${var.role_ids.key_vault_secrets_user}"
    ])
    error_message = "Readers must only get Key Vault Secrets User."
  }
}

run "values_stay_out_of_state" {
  command = plan

  assert {
    condition = alltrue([
      for s in azurerm_key_vault_secret.generated : s.value == null && s.value_wo_version == 1
    ])
    error_message = "Generated values must be write-only."
  }
  # Ephemeral resources cannot be asserted: check what they are fed with.
  assert {
    condition     = length(local.hex_secret_bytes) == 1 && local.hex_secret_bytes["librechat-creds-key"] == 32
    error_message = "64 hex characters must be drawn from 32 random bytes."
  }
  assert {
    condition = (
      length(local.password_secrets) == 1 &&
      local.password_secrets["pg-kagent-owner"].length == 32 &&
      local.password_secrets["pg-kagent-owner"].special == false
    )
    error_message = "Non-hex secrets default to 32 characters without special ones."
  }
  assert {
    condition = (
      azurerm_key_vault_secret.placeholder["scaleway-api-key"].value == null &&
      azurerm_key_vault_secret.placeholder["scaleway-api-key"].value_wo_version == 1
    )
    error_message = "A placeholder is written once: a later apply must not overwrite the value set by hand."
  }
  assert {
    condition     = output.secret_names == toset(["pg-kagent-owner", "librechat-creds-key", "librechat-oidc-client-secret", "scaleway-api-key"])
    error_message = "secret_names must list every secret of the vault."
  }
}

run "secret_version_rotates_generated_secrets_only" {
  command = plan

  variables {
    secret_version = 2
  }

  assert {
    condition = (
      alltrue([for s in azurerm_key_vault_secret.generated : s.value_wo_version == 2]) &&
      azurerm_key_vault_secret.placeholder["scaleway-api-key"].value_wo_version == 1
    )
    error_message = "secret_version must rotate generated secrets and leave placeholders alone."
  }
}

run "reader_of_unknown_secret_is_refused" {
  command = plan

  variables {
    readers = {
      kagent = { principal_id = "33333333-3333-3333-3333-333333333333", secrets = ["no-such-secret"] }
    }
  }

  expect_failures = [var.readers]
}

run "odd_hex_length_is_refused" {
  command = plan

  variables {
    generated_secrets = {
      "pg-kagent-owner"     = {}
      "librechat-creds-key" = { hex = true, length = 33 }
    }
  }

  expect_failures = [var.generated_secrets]
}

run "duplicate_secret_name_is_refused" {
  command = plan

  variables {
    placeholder_secrets = ["scaleway-api-key", "pg-kagent-owner"]
  }

  expect_failures = [var.placeholder_secrets]
}
