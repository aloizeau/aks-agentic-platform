# Plan only, against a mocked provider: no Azure access. Computed attributes are
# unknown at plan time, so every assertion is on a configured value.
mock_provider "azurerm" {}

variables {
  base                          = "agtevt"
  location                      = "swedencentral"
  tags                          = { project = "aks-agentic-platform" }
  tenant_id                     = "00000000-0000-0000-0000-000000000000"
  ai_toolchain_operator_enabled = true
  public_ip_enabled             = false
}

run "cluster_defaults" {
  command = plan

  assert {
    condition     = azurerm_kubernetes_cluster.this.kubernetes_version == "1.37"
    error_message = "Kubernetes must be pinned to 1.37."
  }
  assert {
    condition     = azurerm_kubernetes_cluster.this.sku_tier == "Free"
    error_message = "The default tier is Free."
  }
  assert {
    condition     = azurerm_kubernetes_cluster.this.automatic_upgrade_channel == "patch" && azurerm_kubernetes_cluster.this.node_os_upgrade_channel == "NodeImage"
    error_message = "Upgrade channels must be patch and NodeImage."
  }
  assert {
    condition     = azurerm_kubernetes_cluster.this.default_node_pool[0].os_sku == "AzureLinux"
    error_message = "Nodes must run Azure Linux."
  }
  assert {
    condition     = azurerm_kubernetes_cluster.this.default_node_pool[0].node_count == 3 && azurerm_kubernetes_cluster.this.default_node_pool[0].vm_size == "Standard_D4as_v5"
    error_message = "The pool must be 3 x Standard_D4as_v5."
  }
  assert {
    condition     = azurerm_kubernetes_cluster.this.network_profile[0].network_data_plane == "cilium"
    error_message = "The data plane must be Cilium."
  }
  assert {
    condition     = azurerm_kubernetes_cluster.this.oidc_issuer_enabled && azurerm_kubernetes_cluster.this.workload_identity_enabled
    error_message = "OIDC issuer and Workload Identity must be enabled."
  }
  assert {
    condition     = azurerm_kubernetes_cluster.this.ai_toolchain_operator_enabled
    error_message = "The KAITO add-on must follow ai_toolchain_operator_enabled."
  }
  # The plan 2 Helm providers use the admin kubeconfig.
  assert {
    condition     = azurerm_kubernetes_cluster.this.local_account_disabled == false
    error_message = "Local accounts must stay enabled."
  }
  assert {
    condition     = length(azurerm_role_assignment.cluster_admin) == 0
    error_message = "No admin principal: no cluster role assignment."
  }
}

run "postgres_subnet" {
  command = plan

  assert {
    condition     = azurerm_subnet.postgres.name == "snet-postgres" && azurerm_subnet.postgres.address_prefixes == tolist(["10.40.16.0/28"])
    error_message = "snet-postgres must be 10.40.16.0/28."
  }
  assert {
    condition     = azurerm_subnet.postgres.delegation[0].service_delegation[0].name == "Microsoft.DBforPostgreSQL/flexibleServers"
    error_message = "snet-postgres must be delegated to PostgreSQL flexible server."
  }
  assert {
    condition     = one(azurerm_subnet.postgres.service_endpoint[*].service) == "Microsoft.Storage"
    error_message = "The Storage endpoint added by Azure must be declared."
  }
}

run "no_public_ip" {
  command = plan

  assert {
    condition     = length(azurerm_public_ip.gateway) == 0
    error_message = "public_ip_enabled = false must create no public IP."
  }
}

run "public_ip_and_admin" {
  command = plan

  variables {
    public_ip_enabled         = true
    admin_principal_object_id = "11111111-1111-1111-1111-111111111111"
  }

  assert {
    condition     = length(azurerm_public_ip.gateway) == 1 && azurerm_public_ip.gateway[0].allocation_method == "Static"
    error_message = "public_ip_enabled = true must create one static public IP."
  }
  assert {
    condition     = length(azurerm_role_assignment.cluster_admin) == 3
    error_message = "The admin principal must get the three cluster roles."
  }
}
