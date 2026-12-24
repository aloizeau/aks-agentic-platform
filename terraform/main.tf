data "azurerm_client_config" "current" {}

# -----------------------------------------------------------------------------
# Phase 1 - infrastructure
# -----------------------------------------------------------------------------
module "foundation" {
  source = "./modules/foundation"

  base      = local.base
  location  = var.location
  tags      = local.tags
  tenant_id = data.azurerm_client_config.current.tenant_id

  # The KAITO add-on is free: gpu_enabled only drives the GPU node (phase 2).
  ai_toolchain_operator_enabled = true
  public_ip_enabled             = var.public_exposure != null

  aks_admin_group_object_ids      = var.aks_admin_group_object_ids
  admin_principal_object_id       = data.azurerm_client_config.current.object_id
  api_server_authorized_ip_ranges = var.aks_api_authorized_ip_ranges
}

module "ai" {
  source = "./modules/ai"

  base = local.base
  # Foundry lives in its own region; it stays in the platform resource group.
  location            = var.ai_location
  resource_group_name = module.foundation.resource_group_name
  tags                = local.tags
  log_analytics_id    = module.foundation.log_analytics_workspace_id
  model_deployments   = var.model_deployments
}

module "identity" {
  source = "./modules/identity"

  base                = local.base
  location            = var.location
  resource_group_name = module.foundation.resource_group_name
  tags                = local.tags
  tenant_id           = data.azurerm_client_config.current.tenant_id
  oidc_issuer_url     = module.foundation.oidc_issuer_url

  workload_identities             = local.workload_identities
  public_hosts                    = local.public_hosts
  authorized_principal_object_ids = var.authorized_principal_object_ids
}

module "data" {
  source = "./modules/data"

  base                = local.base
  location            = var.location
  resource_group_name = module.foundation.resource_group_name
  tags                = local.tags
  tenant_id           = data.azurerm_client_config.current.tenant_id
  vnet_id             = module.foundation.vnet_id
  postgres_subnet_id  = module.foundation.postgres_subnet_id

  # The database preparation Job creates the PostgreSQL roles.
  entra_admin = {
    object_id = module.identity.workload_identities["db-prep"].principal_id
    name      = module.identity.workload_identities["db-prep"].name
  }
}

module "secrets" {
  source = "./modules/secrets"

  base                = local.base
  location            = var.location
  resource_group_name = module.foundation.resource_group_name
  tags                = local.tags
  subscription_id     = var.subscription_id
  tenant_id           = data.azurerm_client_config.current.tenant_id
  deployer_object_id  = data.azurerm_client_config.current.object_id
  role_ids            = local.role_ids

  generated_secrets   = local.generated_secrets
  external_secrets    = { "librechat-oidc-client-secret" = module.identity.librechat_client_secret }
  placeholder_secrets = ["scaleway-api-key"]
  readers             = local.secret_readers
}

# -----------------------------------------------------------------------------
# Azure roles of the workload identities. Key Vault access is granted secret by
# secret in modules/secrets, the public IP's role is in public.tf.
# -----------------------------------------------------------------------------
resource "azurerm_role_assignment" "workload" {
  for_each = {
    gateway-foundry = {
      workload = "gateway"
      scope    = module.ai.foundry_account_id
      role_id  = local.role_ids.cognitive_services_user
    }
    gateway-public-foundry = {
      workload = "gateway-public"
      scope    = module.ai.foundry_account_id
      role_id  = local.role_ids.cognitive_services_user
    }
    # Grafana queries the container logs with no secret.
    grafana-logs = {
      workload = "grafana"
      scope    = module.foundation.log_analytics_workspace_id
      role_id  = local.role_ids.log_analytics_reader
    }
  }

  scope              = each.value.scope
  role_definition_id = "${local.role_definition_prefix}/${each.value.role_id}"
  principal_id       = module.identity.workload_identities[each.value.workload].principal_id
  principal_type     = "ServicePrincipal"
}
