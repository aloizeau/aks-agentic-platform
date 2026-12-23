terraform {
  required_version = ">= 1.11.0"

  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 5.6" }
    random  = { source = "hashicorp/random", version = "~> 3.7" }
    time    = { source = "hashicorp/time", version = "~> 0.14" }
  }
}

locals {
  role_definition_prefix = "/subscriptions/${var.subscription_id}/providers/Microsoft.Authorization/roleDefinitions"

  # Inputs of the two ephemeral sources. Kept in locals because terraform test
  # cannot assert on ephemeral resources.
  password_secrets = { for name, s in var.generated_secrets : name => s if !s.hex }
  # Two hex characters per random byte.
  hex_secret_bytes = { for name, s in var.generated_secrets : name => s.length / 2 if s.hex }

  # Secret name => ID usable as a role assignment scope. Versionless: the access
  # holds across rotations.
  secret_scopes = merge(
    { for name, s in azurerm_key_vault_secret.generated : name => s.resource_versionless_id },
    { for name, s in azurerm_key_vault_secret.external : name => s.resource_versionless_id },
    { for name, s in azurerm_key_vault_secret.placeholder : name => s.resource_versionless_id },
  )

  # One entry per (reader, secret) pair.
  reader_secrets = merge([
    for reader, r in var.readers : {
      for secret in r.secrets : "${reader}/${secret}" => {
        principal_id = r.principal_id
        secret       = secret
      }
    }
  ]...)
}

# Public endpoint, access by Azure RBAC only. No purge protection: with the
# provider purging on destroy, the platform can be redeployed under this name.
resource "azurerm_key_vault" "this" {
  name                = "kv-${var.base}"
  location            = var.location
  resource_group_name = var.resource_group_name
  tenant_id           = var.tenant_id
  sku_name            = "standard"

  rbac_authorization_enabled    = true
  public_network_access_enabled = true
  soft_delete_retention_days    = 7
  purge_protection_enabled      = false

  tags = var.tags
}

# In RBAC mode, creating the vault grants no access to its secrets: the identity
# running Terraform needs this before it can write them.
resource "azurerm_role_assignment" "deployer" {
  scope              = azurerm_key_vault.this.id
  role_definition_id = "${local.role_definition_prefix}/${var.role_ids.key_vault_secrets_officer}"
  principal_id       = var.deployer_object_id
}

# A new role assignment takes a while to reach the Key Vault data plane, and the
# provider reads a secret before creating it: without this wait, the first apply
# (and a redeployment after destroy) fails with 403. The trigger makes it happen
# only when the assignment is created or replaced.
resource "time_sleep" "deployer_rbac" {
  create_duration = "90s"

  triggers = {
    officer_assignment_id = azurerm_role_assignment.deployer.id
  }
}

# Generated values are ephemeral and write-only: they are stored in Key Vault
# only, neither in the plan nor in the state. A new value is drawn on every run
# but written only when secret_version changes.
ephemeral "random_password" "this" {
  for_each = local.password_secrets

  length  = each.value.length
  special = each.value.special
}

ephemeral "random_bytes" "hex" {
  for_each = local.hex_secret_bytes

  length = each.value
}

resource "azurerm_key_vault_secret" "generated" {
  for_each = var.generated_secrets

  name             = each.key
  key_vault_id     = azurerm_key_vault.this.id
  value_wo         = each.value.hex ? ephemeral.random_bytes.hex[each.key].hex : ephemeral.random_password.this[each.key].result
  value_wo_version = var.secret_version
  tags             = var.tags

  depends_on = [time_sleep.deployer_rbac]
}

# Not write-only: the value is already in the state of the module producing it,
# and a plain value lets a rotation there reach the vault without a version bump.
resource "azurerm_key_vault_secret" "external" {
  for_each = toset(nonsensitive(keys(var.external_secrets)))

  name         = each.key
  key_vault_id = azurerm_key_vault.this.id
  value        = var.external_secrets[each.key]
  tags         = var.tags

  depends_on = [time_sleep.deployer_rbac]
}

# Created so that readers can be granted before the real value exists. The fixed
# value_wo_version means the dummy value is written once: a later apply does not
# overwrite what was set by hand.
resource "azurerm_key_vault_secret" "placeholder" {
  for_each = var.placeholder_secrets

  name             = each.value
  key_vault_id     = azurerm_key_vault.this.id
  value_wo         = "to-be-set"
  value_wo_version = 1
  tags             = var.tags

  depends_on = [time_sleep.deployer_rbac]

  lifecycle {
    # A version set by hand carries its own tags.
    ignore_changes = [tags]
  }
}

# On each secret, never on the vault: an identity reads its own secrets only.
resource "azurerm_role_assignment" "reader" {
  for_each = local.reader_secrets

  scope              = local.secret_scopes[each.value.secret]
  role_definition_id = "${local.role_definition_prefix}/${var.role_ids.key_vault_secrets_user}"
  principal_id       = each.value.principal_id
  principal_type     = "ServicePrincipal"
}
