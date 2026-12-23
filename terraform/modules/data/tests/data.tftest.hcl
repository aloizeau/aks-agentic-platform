# Plan only, against a mocked provider: no Azure access. random is not mocked:
# it runs locally and only generates the ephemeral administrator password.
mock_provider "azurerm" {}

# Known at plan time, so that the wiring between the DNS zone and the server can
# be asserted.
override_resource {
  target          = azurerm_private_dns_zone.this
  override_during = plan
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt/providers/Microsoft.Network/privateDnsZones/agtevt.private.postgres.database.azure.com"
  }
}

variables {
  base                = "agtevt"
  location            = "swedencentral"
  resource_group_name = "rg-agtevt"
  tags                = { event = "paris-2027-02" }
  vnet_id             = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt/providers/Microsoft.Network/virtualNetworks/vnet-agtevt"
  postgres_subnet_id  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt/providers/Microsoft.Network/virtualNetworks/vnet-agtevt/subnets/snet-postgres"
  tenant_id           = "11111111-1111-1111-1111-111111111111"
  entra_admin         = { object_id = "22222222-2222-2222-2222-222222222222", name = "id-agtevt-dbinit" }
}

run "private_server_defaults" {
  command = plan

  assert {
    condition = (
      azurerm_postgresql_flexible_server.this.name == "psql-agtevt" &&
      azurerm_postgresql_flexible_server.this.sku_name == "B_Standard_B1ms" &&
      azurerm_postgresql_flexible_server.this.version == "17" &&
      azurerm_postgresql_flexible_server.this.storage_mb == 32768
    )
    error_message = "The server must be psql-<base>, PostgreSQL 17 on the smallest Burstable SKU with 32 GiB."
  }
  assert {
    condition     = azurerm_postgresql_flexible_server.this.backup_retention_days == 7 && length(azurerm_postgresql_flexible_server.this.high_availability) == 0
    error_message = "Backups must be kept 7 days, without high availability."
  }
  assert {
    condition     = azurerm_postgresql_flexible_server.this.public_network_access_enabled == false
    error_message = "Public network access must be disabled."
  }
  assert {
    condition     = azurerm_postgresql_flexible_server.this.delegated_subnet_id == var.postgres_subnet_id
    error_message = "The server must be injected in the delegated subnet."
  }
  assert {
    condition = (
      azurerm_private_dns_zone.this.name == "agtevt.private.postgres.database.azure.com" &&
      azurerm_private_dns_zone_virtual_network_link.this.virtual_network_id == var.vnet_id &&
      azurerm_private_dns_zone_virtual_network_link.this.private_dns_zone_id == azurerm_private_dns_zone.this.id &&
      azurerm_postgresql_flexible_server.this.private_dns_zone_id == azurerm_private_dns_zone.this.id
    )
    error_message = "The server must use the private DNS zone of <base>, linked to the VNet."
  }
  assert {
    condition = (
      azurerm_postgresql_flexible_server.this.authentication[0].active_directory_auth_enabled &&
      azurerm_postgresql_flexible_server.this.authentication[0].password_auth_enabled &&
      azurerm_postgresql_flexible_server.this.authentication[0].tenant_id == var.tenant_id
    )
    error_message = "Both Entra ID and password authentication must be enabled."
  }
  assert {
    condition = (
      azurerm_postgresql_flexible_server.this.administrator_login == "psqladmin" &&
      azurerm_postgresql_flexible_server.this.administrator_password == null &&
      azurerm_postgresql_flexible_server.this.administrator_password_wo_version == 1
    )
    error_message = "The local administrator password must be write-only, never held in the plan or state."
  }
  assert {
    condition = (
      azurerm_postgresql_flexible_server_active_directory_administrator.this.object_id == var.entra_admin.object_id &&
      azurerm_postgresql_flexible_server_active_directory_administrator.this.principal_name == var.entra_admin.name &&
      azurerm_postgresql_flexible_server_active_directory_administrator.this.principal_type == "ServicePrincipal" &&
      azurerm_postgresql_flexible_server_active_directory_administrator.this.tenant_id == var.tenant_id &&
      azurerm_postgresql_flexible_server_active_directory_administrator.this.server_name == "psql-agtevt"
    )
    error_message = "The Entra ID administrator must be the given managed identity."
  }
  assert {
    condition     = sort([for d in azurerm_postgresql_flexible_server_database.this : d.name]) == tolist(["agentregistry", "kagent"])
    error_message = "The databases kagent and agentregistry must be created."
  }
  assert {
    condition     = output.server_name == "psql-agtevt" && tolist(output.databases) == tolist(["kagent", "agentregistry"])
    error_message = "The server name and the database names must be exposed."
  }
}
