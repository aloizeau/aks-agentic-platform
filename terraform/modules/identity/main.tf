terraform {
  required_version = ">= 1.11.0"

  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 5.6" }
    azuread = { source = "hashicorp/azuread", version = "~> 3.9" }
    random  = { source = "hashicorp/random", version = "~> 3.7" }
  }
}

data "azuread_client_config" "current" {}

locals {
  # Microsoft Graph and the OpenID Connect scopes: well-known IDs, the same in
  # every tenant.
  graph_app_id = "00000003-0000-0000-c000-000000000000"
  graph_scopes = {
    openid         = "37f7f235-527c-4136-accd-4a02d197296e"
    profile        = "14dad69e-099b-42c9-810b-d002981feec1"
    email          = "64a6cdd6-aab1-4aaf-94b8-3cc8405e90d0"
    offline_access = "7427e0e9-2fba-42fe-b0c0-848c9e6a8182"
  }

  # The portal signs users in only: no refresh token.
  portal_graph_scopes = ["openid", "profile", "email"]

  # The gateway API scope, named once for the app, the grant and the output.
  agents_scope = "agents.invoke"

  # Global constant across Azure public cloud. Changing it breaks the exchange.
  token_exchange_audience = "api://AzureADTokenExchange"

  # The portal only exists in front of published admin UIs.
  portal_enabled = var.public_hosts != null

  # Who may sign in: the identity running Terraform (unless
  # assign_current_principal = false, as in CI) plus the users or groups of
  # authorized_principal_object_ids, on every app that faces people. Stable
  # keys: a CI apply and a workstation apply must compute the same set, or each
  # removes the other's.
  authorized_principals = setunion(
    var.assign_current_principal ? [data.azuread_client_config.current.object_id] : [],
    var.authorized_principal_object_ids,
  )
  people_apps = merge(
    {
      gateway_api = azuread_service_principal.gateway_api.object_id
      librechat   = azuread_service_principal.librechat.object_id
    },
    { for sp in azuread_service_principal.portal : "portal" => sp.object_id },
  )
  people_assignments = {
    for pair in setproduct(keys(local.people_apps), local.authorized_principals) :
    "${pair[0]}/${pair[1]}" => { app = pair[0], principal = pair[1] }
  }
}

# -----------------------------------------------------------------------------
# Workload Identity: pods authenticate to Azure with no secret at all.
# AKS publishes an OIDC discovery document, Entra ID trusts it through a
# federated credential limited to one namespace/serviceaccount pair, and the
# pod's projected token is exchanged for an access token. Azure roles are
# assigned by the root module.
# -----------------------------------------------------------------------------
resource "azurerm_user_assigned_identity" "workload" {
  for_each = var.workload_identities

  name                = "id-${var.base}-${each.key}"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_federated_identity_credential" "workload" {
  for_each = var.workload_identities

  name                      = "fic-${each.key}"
  user_assigned_identity_id = azurerm_user_assigned_identity.workload[each.key].id
  issuer                    = var.oidc_issuer_url

  # This exact string is the whole security boundary: only this service account
  # in this namespace can assume this identity.
  subject  = "system:serviceaccount:${each.value.namespace}:${each.value.service_account}"
  audience = [local.token_exchange_audience]
}

# The other service accounts of an identity. A resource of their own, so that the
# addresses above never change, and one write at a time: Azure refuses
# concurrent writes of federated credentials on the same identity.
resource "azurerm_federated_identity_credential" "additional" {
  for_each = var.additional_federations

  name                      = "fic-${each.key}"
  user_assigned_identity_id = azurerm_user_assigned_identity.workload[each.value.identity].id
  issuer                    = var.oidc_issuer_url
  subject                   = "system:serviceaccount:${each.value.namespace}:${each.value.service_account}"
  audience                  = [local.token_exchange_audience]

  depends_on = [azurerm_federated_identity_credential.workload]
}

# -----------------------------------------------------------------------------
# Entra ID applications for end-user sign-in.
#   - the API app (agentgateway) defines the scope and is the token audience
#   - LibreChat does the code flow and requests that scope
#   - the portal app is oauth2-proxy's, in front of the admin UIs
# The gateway validates an access token, never an id_token.
# -----------------------------------------------------------------------------
resource "random_uuid" "scope_agents_invoke" {}

resource "azuread_application" "gateway_api" {
  display_name     = "agentgateway-api-${var.base}"
  owners           = [data.azuread_client_config.current.object_id]
  sign_in_audience = "AzureADMyOrg"

  api {
    # The provider default is 1, which changes the `aud` claim from the
    # client-ID GUID to api://<app-id> and ends in 401.
    requested_access_token_version = 2

    oauth2_permission_scope {
      id                         = random_uuid.scope_agents_invoke.result
      value                      = local.agents_scope
      type                       = "User"
      enabled                    = true
      admin_consent_display_name = "Invoke AI agents"
      admin_consent_description  = "Allows the app to call AI agents and models through the gateway on behalf of the signed-in user."
      user_consent_display_name  = "Invoke AI agents on your behalf"
      user_consent_description   = "Allows the app to call AI agents on your behalf."
    }
  }

  lifecycle {
    # Owned by azuread_application_identifier_uri below (the URI contains the
    # client ID): without this, the next apply would remove it.
    ignore_changes = [identifier_uris]
  }
}

resource "azuread_application_identifier_uri" "gateway_api" {
  application_id = azuread_application.gateway_api.id
  identifier_uri = "api://${azuread_application.gateway_api.client_id}"
}

# Lets `az account get-access-token --scope api://<id>/agents.invoke` mint a
# user token for the gateway without a consent prompt. The client ID is the
# Azure CLI's, a Microsoft first-party public client.
resource "azuread_application_pre_authorized" "azure_cli" {
  application_id       = azuread_application.gateway_api.id
  authorized_client_id = "04b07795-8ddb-461a-bbee-02f9e1bf7b46"
  permission_ids       = [random_uuid.scope_agents_invoke.result]
}

resource "azuread_service_principal" "gateway_api" {
  client_id = azuread_application.gateway_api.client_id
  owners    = [data.azuread_client_config.current.object_id]

  # Only assigned users and groups get a token. Without this, every account of
  # the tenant, guests included, can call the models.
  app_role_assignment_required = true

  lifecycle {
    precondition {
      condition     = length(local.authorized_principals) > 0
      error_message = "Nobody could sign in: with assign_current_principal = false, authorized_principal_object_ids needs at least one user or group."
    }
  }
}

resource "azuread_application" "librechat" {
  display_name     = "librechat-${var.base}"
  owners           = [data.azuread_client_config.current.object_id]
  sign_in_audience = "AzureADMyOrg"

  web {
    # LibreChat's OpenID callback path. localhost (port-forward) only when
    # nothing is public: a published LibreChat keeps a single redirect URI.
    redirect_uris = [
      var.public_hosts == null
      ? "http://localhost:3080/oauth/openid/callback"
      : "https://${var.public_hosts["chat"]}/oauth/openid/callback"
    ]
    implicit_grant {
      access_token_issuance_enabled = false # authorization code flow only
      id_token_issuance_enabled     = false
    }
  }

  required_resource_access {
    resource_app_id = azuread_application.gateway_api.client_id
    resource_access {
      id   = random_uuid.scope_agents_invoke.result
      type = "Scope"
    }
  }

  required_resource_access {
    resource_app_id = local.graph_app_id
    dynamic "resource_access" {
      for_each = local.graph_scopes
      content {
        id   = resource_access.value
        type = "Scope"
      }
    }
  }
}

resource "azuread_service_principal" "librechat" {
  client_id = azuread_application.librechat.client_id
  owners    = [data.azuread_client_config.current.object_id]

  app_role_assignment_required = true
}

# The only client secret of the platform: LibreChat cannot sign in with a
# federated token.
resource "azuread_application_password" "librechat" {
  application_id = azuread_application.librechat.id
  display_name   = "poc-secret"
  end_date       = timeadd(timestamp(), "2160h") # 90 days

  lifecycle { ignore_changes = [end_date] }
}

# Sign-in in front of the admin UIs published on the internet, which have none
# of their own here. No client secret: oauth2-proxy presents its service
# account token (federated credential below).
resource "azuread_application" "portal" {
  count = local.portal_enabled ? 1 : 0

  display_name     = "portal-${var.base}"
  owners           = [data.azuread_client_config.current.object_id]
  sign_in_audience = "AzureADMyOrg"

  web {
    # oauth2-proxy's callback path, one per protected host.
    redirect_uris = [
      for key in ["grafana", "kagent", "registry"] : "https://${var.public_hosts[key]}/oauth2/callback"
    ]
    implicit_grant {
      access_token_issuance_enabled = false
      id_token_issuance_enabled     = false
    }
  }

  required_resource_access {
    resource_app_id = local.graph_app_id
    dynamic "resource_access" {
      for_each = { for k in local.portal_graph_scopes : k => local.graph_scopes[k] }
      content {
        id   = resource_access.value
        type = "Scope"
      }
    }
  }
}

resource "azuread_application_federated_identity_credential" "portal" {
  count = local.portal_enabled ? 1 : 0

  application_id = azuread_application.portal[0].id
  display_name   = "oauth2-proxy"
  issuer         = var.oidc_issuer_url
  subject        = "system:serviceaccount:portal:oauth2-proxy"
  audiences      = [local.token_exchange_audience]
}

resource "azuread_service_principal" "portal" {
  count = local.portal_enabled ? 1 : 0

  client_id = azuread_application.portal[0].client_id
  owners    = [data.azuread_client_config.current.object_id]

  app_role_assignment_required = true
}

# Default access (no app role defined: the all-zero role ID) for each allowed
# principal on each people-facing app.
resource "azuread_app_role_assignment" "people" {
  for_each = local.people_assignments

  app_role_id         = "00000000-0000-0000-0000-000000000000"
  principal_object_id = each.value.principal
  resource_object_id  = local.people_apps[each.value.app]
}

# -----------------------------------------------------------------------------
# Tenant-wide admin consent. Where assignment is required, Entra ID does not let
# users consent for themselves: without these grants an assigned non-admin gets
# "need admin approval".
# The operator running Terraform needs a role allowed to grant tenant-wide
# consent (Cloud Application Administrator, Application Administrator or higher;
# DelegatedPermissionGrant.ReadWrite.All for a service principal).
# -----------------------------------------------------------------------------

# Microsoft Graph's service principal exists in every tenant and belongs to
# Microsoft: read it, never manage it (a resource would put it in the state and
# a destroy would try to delete it).
data "azuread_service_principal" "msgraph" {
  client_id = local.graph_app_id
}

resource "azuread_service_principal_delegated_permission_grant" "librechat_gateway" {
  service_principal_object_id          = azuread_service_principal.librechat.object_id
  resource_service_principal_object_id = azuread_service_principal.gateway_api.object_id
  claim_values                         = [local.agents_scope]
}

resource "azuread_service_principal_delegated_permission_grant" "librechat_graph" {
  service_principal_object_id          = azuread_service_principal.librechat.object_id
  resource_service_principal_object_id = data.azuread_service_principal.msgraph.object_id
  claim_values                         = keys(local.graph_scopes)
}

resource "azuread_service_principal_delegated_permission_grant" "portal_graph" {
  count = local.portal_enabled ? 1 : 0

  service_principal_object_id          = azuread_service_principal.portal[0].object_id
  resource_service_principal_object_id = data.azuread_service_principal.msgraph.object_id
  claim_values                         = local.portal_graph_scopes
}
