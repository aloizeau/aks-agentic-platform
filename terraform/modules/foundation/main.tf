terraform {
  required_version = ">= 1.11.0"

  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 5.6" }
  }
}

resource "azurerm_resource_group" "this" {
  name     = "rg-${var.base}"
  location = var.location
  tags     = var.tags
}

resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${var.base}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = var.tags
}

resource "azurerm_virtual_network" "this" {
  name                = "vnet-${var.base}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  address_space       = ["10.40.0.0/16"]
  tags                = var.tags
}

resource "azurerm_subnet" "aks" {
  name                 = "snet-aks"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.40.0.0/20"]
}

# Private access for PostgreSQL flexible server: the subnet is delegated to the
# service and can hold nothing else.
resource "azurerm_subnet" "postgres" {
  name                 = "snet-postgres"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.40.16.0/28"]

  delegation {
    name = "postgres"
    service_delegation {
      name    = "Microsoft.DBforPostgreSQL/flexibleServers"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }

  # Azure adds this endpoint itself with the first server (WAL archiving).
  # Declared so that a later apply does not remove it.
  service_endpoint {
    service = "Microsoft.Storage"
  }
}

# Static public IP for the public agentgateway Gateway (root variable public_exposure).
# Declared before the cluster and depended on by it, so that `terraform destroy`
# deletes the cluster — and the load balancer holding this IP — first.
resource "azurerm_public_ip" "gateway" {
  count = var.public_ip_enabled ? 1 : 0

  name                = "pip-${var.base}-gateway"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = var.tags
}

resource "azurerm_kubernetes_cluster" "this" {
  name                = "aks-${var.base}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  dns_prefix          = var.base
  kubernetes_version  = var.kubernetes_version
  sku_tier            = var.aks_sku_tier
  node_resource_group = "rg-${var.base}-nodes"

  # Patch releases of the pinned minor, and weekly node images.
  automatic_upgrade_channel = "patch"
  node_os_upgrade_channel   = "NodeImage"

  # The two flags the whole keyless story depends on. oidc_issuer_enabled
  # publishes the cluster's OIDC discovery document, which Entra ID federates
  # against; workload_identity_enabled installs the mutating webhook that
  # projects the service-account token into pods.
  oidc_issuer_enabled       = true
  workload_identity_enabled = true

  # AKS AI toolchain operator add-on (KAITO): serves open models with vLLM and
  # provisions the GPU node each Workspace asks for. Needs the OIDC issuer.
  ai_toolchain_operator_enabled = var.ai_toolchain_operator_enabled

  role_based_access_control_enabled = true
  # PoC: the presenter and Terraform (Helm providers included) use the admin
  # kubeconfig. Its client certificate cannot be revoked and lives in the Terraform state: in
  # production, set true and grant aks_admin_group_object_ids instead.
  local_account_disabled = false

  # Who may reach the API server at all. Empty = the whole internet, then only
  # authentication protects it: set your workstation and CI egress ranges.
  dynamic "api_server_access_profile" {
    for_each = length(var.api_server_authorized_ip_ranges) > 0 ? [1] : []
    content {
      authorized_ip_ranges = var.api_server_authorized_ip_ranges
    }
  }

  # Microsoft Entra ID authentication with Azure RBAC: Azure role assignments on
  # the cluster, here the identity running Terraform
  # (azurerm_role_assignment.cluster_admin). Enabling Entra ID on an existing
  # cluster is in place but one-way. The admin kubeconfig (--admin) still works.
  azure_active_directory_role_based_access_control {
    tenant_id              = var.tenant_id
    azure_rbac_enabled     = true
    admin_group_object_ids = var.aks_admin_group_object_ids
  }

  # A single pool, every node of the same size: Agent Substrate memory snapshots
  # depend on the CPU they were taken on.
  default_node_pool {
    name            = "system"
    vm_size         = var.node_vm_size
    node_count      = var.node_count
    vnet_subnet_id  = azurerm_subnet.aks.id
    os_disk_size_gb = 64
    os_sku          = "AzureLinux"
    max_pods        = 60
    upgrade_settings { max_surge = "10%" }

    # Lets AKS change the node SKU in place: it spins up this temporary pool,
    # drains onto it, then recreates "system" on the new vm_size.
    temporary_name_for_rotation = "systmp"
  }

  identity { type = "SystemAssigned" }

  # Required block in azurerm 5. Manual = classic node pools, as declared here;
  # KAITO brings its own GPU provisioner, so node auto-provisioning stays off.
  node_provisioning_profile {
    mode = "Manual"
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_policy      = "cilium"
    network_data_plane  = "cilium"
    load_balancer_sku   = "standard"
    outbound_type       = "loadBalancer"
  }

  oms_agent {
    log_analytics_workspace_id      = azurerm_log_analytics_workspace.this.id
    msi_auth_for_monitoring_enabled = true
  }

  workload_autoscaler_profile { keda_enabled = false }

  tags = var.tags

  depends_on = [azurerm_public_ip.gateway]

  lifecycle {
    ignore_changes = [
      # A manual scale must not be reverted by the next apply.
      default_node_pool[0].node_count,
    ]
  }
}

# The identity running Terraform administers the whole cluster, on both planes:
#   - Kubernetes API (data plane): every resource, every namespace, through
#     Entra ID (kubelogin, no --admin) — needs azure_rbac_enabled above;
#   - AKS resource (control plane): upgrades, node pools, add-ons, and the
#     admin and user kubeconfigs (listClusterAdminCredential, the credentials
#     the kubernetes and helm providers use).
# null (admin_principal_object_id, e.g. in CI): no assignment, because
# a CI identity may only grant the roles listed in its ABAC condition.
# Azure role assignments take up to 5 minutes to reach the Kubernetes API.
locals {
  cluster_admin_roles = var.admin_principal_object_id == null ? {} : {
    kubernetes_api   = "Azure Kubernetes Service RBAC Cluster Admin"
    admin_kubeconfig = "Azure Kubernetes Service Cluster Admin Role"
    control_plane    = "Azure Kubernetes Service Contributor Role"
  }
}

resource "azurerm_role_assignment" "cluster_admin" {
  for_each = local.cluster_admin_roles

  scope                = azurerm_kubernetes_cluster.this.id
  role_definition_name = each.value
  principal_id         = var.admin_principal_object_id
  description          = "Identity running Terraform: administers the AKS cluster (${each.key})."
}

# -----------------------------------------------------------------------------
# Container registry for the platform's images.
# No admin user: pushes use Entra ID (az acr build, OIDC), the nodes pull with
# the kubelet identity.
# -----------------------------------------------------------------------------
resource "azurerm_container_registry" "this" {
  name                = "acr${var.base}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  sku                 = "Standard"
  admin_enabled       = false
  tags                = var.tags
}

resource "azurerm_role_assignment" "kubelet_acr_pull" {
  scope                = azurerm_container_registry.this.id
  role_definition_name = "AcrPull"
  # AKS always returns a kubelet identity, unknown until apply. The nil UUID is
  # only for mocked providers (terraform test), which plan the block as empty.
  principal_id = coalesce(
    one(azurerm_kubernetes_cluster.this.kubelet_identity[*].object_id),
    "00000000-0000-0000-0000-000000000000",
  )
  principal_type = "ServicePrincipal"
}

# -----------------------------------------------------------------------------
# Container logs -> Log Analytics.
# With msi_auth_for_monitoring_enabled the oms_agent block only installs the
# agent: without a data collection rule associated to the cluster, nothing is
# ingested (ContainerLogV2 stays empty).
# The association MUST be named ContainerInsightsExtension.
# -----------------------------------------------------------------------------
resource "azurerm_monitor_data_collection_rule" "container_insights" {
  name                = "dcr-ci-${var.base}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  tags                = var.tags

  destinations {
    log_analytics {
      name                  = "ciworkspace"
      workspace_resource_id = azurerm_log_analytics_workspace.this.id
    }
  }

  data_flow {
    streams      = ["Microsoft-ContainerLogV2"]
    destinations = ["ciworkspace"]
  }

  data_sources {
    extension {
      name           = "ContainerInsightsExtension"
      extension_name = "ContainerInsights"
      streams        = ["Microsoft-ContainerLogV2"]
      extension_json = jsonencode({
        dataCollectionSettings = {
          interval               = "1m"
          namespaceFilteringMode = "Off"
          enableContainerLogV2   = true
        }
      })
    }
  }
}

resource "azurerm_monitor_data_collection_rule_association" "container_insights" {
  name                    = "ContainerInsightsExtension"
  target_resource_id      = azurerm_kubernetes_cluster.this.id
  data_collection_rule_id = azurerm_monitor_data_collection_rule.container_insights.id
}
