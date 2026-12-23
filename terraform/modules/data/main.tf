terraform {
  required_version = ">= 1.11.0"

  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 5.6" }
    random  = { source = "hashicorp/random", version = "~> 3.7" }
  }
}

# Private access: the server gets an address in the delegated subnet, and its
# name resolves only through this zone, from the networks linked to it.
resource "azurerm_private_dns_zone" "this" {
  name                = "${var.base}.private.postgres.database.azure.com"
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "this" {
  name                = "pdnslink-${var.base}-postgres"
  private_dns_zone_id = azurerm_private_dns_zone.this.id
  virtual_network_id  = var.vnet_id
  tags                = var.tags
}

# Azure requires a local administrator while password authentication is on.
# Nobody uses it: the password is ephemeral and write-only, so it is stored
# neither in the plan nor in the state. To regain access, reset it in Azure.
ephemeral "random_password" "administrator" {
  length      = 32
  min_lower   = 1
  min_upper   = 1
  min_numeric = 1
  min_special = 1
}

resource "azurerm_postgresql_flexible_server" "this" {
  name                = "psql-${var.base}"
  location            = var.location
  resource_group_name = var.resource_group_name
  version             = var.postgres_version
  sku_name            = var.sku_name
  storage_mb          = var.storage_mb

  delegated_subnet_id           = var.postgres_subnet_id
  private_dns_zone_id           = azurerm_private_dns_zone.this.id
  public_network_access_enabled = false

  # Entra ID for the administrator; passwords for the application users
  # (kagent, Substrate, agentregistry), which cannot use Entra ID.
  authentication {
    active_directory_auth_enabled = true
    password_auth_enabled         = true
    tenant_id                     = var.tenant_id
  }

  administrator_login               = "psqladmin"
  administrator_password_wo         = ephemeral.random_password.administrator.result
  administrator_password_wo_version = 1

  # No high_availability block: a single instance.
  backup_retention_days = 7

  tags = var.tags

  # Azure refuses a private server whose DNS zone is not yet linked to the VNet.
  depends_on = [azurerm_private_dns_zone_virtual_network_link.this]

  lifecycle {
    # Azure picks the availability zone: without this, the next plan tries to
    # move the server out of it, which the API refuses.
    ignore_changes = [zone]
  }
}

resource "azurerm_postgresql_flexible_server_database" "this" {
  for_each = toset(var.databases)

  name      = each.value
  server_id = azurerm_postgresql_flexible_server.this.id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

resource "azurerm_postgresql_flexible_server_active_directory_administrator" "this" {
  server_name         = azurerm_postgresql_flexible_server.this.name
  resource_group_name = var.resource_group_name
  tenant_id           = var.tenant_id
  object_id           = var.entra_admin.object_id
  principal_name      = var.entra_admin.name
  principal_type      = "ServicePrincipal"

  # The server rejects management operations that run at the same time.
  depends_on = [azurerm_postgresql_flexible_server_database.this]
}
