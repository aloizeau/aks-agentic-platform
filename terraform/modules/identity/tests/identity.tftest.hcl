# Plan only, against mocked providers: no Azure nor Entra ID access.
mock_provider "azurerm" {}
mock_provider "azuread" {}

override_data {
  target          = data.azuread_client_config.current
  override_during = plan
  values = {
    object_id = "22222222-2222-2222-2222-222222222222"
  }
}

override_data {
  target          = data.azuread_service_principal.msgraph
  override_during = plan
  values          = { object_id = "99999999-0000-0000-0000-000000000003" }
}

# Client and object IDs are computed, so unknown at plan: give each app its own,
# so that redirects, permissions and assignments can be told apart.
override_resource {
  target          = azuread_application.gateway_api
  override_during = plan
  values = {
    id        = "/applications/aaaaaaaa-0000-0000-0000-000000000001"
    client_id = "aaaaaaaa-0000-0000-0000-000000000002"
  }
}
override_resource {
  target          = azuread_application.librechat
  override_during = plan
  values = {
    id        = "/applications/bbbbbbbb-0000-0000-0000-000000000001"
    client_id = "bbbbbbbb-0000-0000-0000-000000000002"
  }
}
override_resource {
  target          = azuread_application.portal
  override_during = plan
  values = {
    id        = "/applications/cccccccc-0000-0000-0000-000000000001"
    client_id = "cccccccc-0000-0000-0000-000000000002"
  }
}
override_resource {
  target          = azuread_service_principal.gateway_api
  override_during = plan
  values          = { object_id = "aaaaaaaa-0000-0000-0000-000000000003" }
}
override_resource {
  target          = azuread_service_principal.librechat
  override_during = plan
  values          = { object_id = "bbbbbbbb-0000-0000-0000-000000000003" }
}
override_resource {
  target          = azuread_service_principal.portal
  override_during = plan
  values          = { object_id = "cccccccc-0000-0000-0000-000000000003" }
}

variables {
  base                = "agtevt"
  location            = "swedencentral"
  resource_group_name = "rg-agtevt"
  tags                = { event = "paris-2027-02" }
  oidc_issuer_url     = "https://swedencentral.oic.prod-aks.azure.com/tenant/cluster/"
  tenant_id           = "11111111-1111-1111-1111-111111111111"

  additional_federations = {
    "db-prep-agentregistry" = { identity = "db-prep", namespace = "agentregistry", service_account = "db-prep" }
  }

  workload_identities = {
    "gateway"        = { namespace = "agentgateway-system", service_account = "ai-gateway" }
    "gateway-public" = { namespace = "agentgateway-system", service_account = "public-gateway" }
    "kagent"         = { namespace = "kagent", service_account = "keyvault-reader" }
    "substrate"      = { namespace = "ate-system", service_account = "keyvault-reader" }
    "db-prep"        = { namespace = "kagent", service_account = "db-prep" }
    "librechat"      = { namespace = "librechat", service_account = "keyvault-reader" }
    "agentregistry"  = { namespace = "agentregistry", service_account = "keyvault-reader" }
    "portal"         = { namespace = "portal", service_account = "oauth2-proxy" }
    "grafana"        = { namespace = "monitoring", service_account = "kps-grafana" }
  }

  public_hosts = {
    chat     = "events.example.org"
    grafana  = "grafana.events.example.org"
    kagent   = "kagent.events.example.org"
    registry = "registry.events.example.org"
  }

  authorized_principal_object_ids = ["33333333-3333-3333-3333-333333333333"]
  assign_current_principal        = false
}

run "workload_identities" {
  command = plan

  assert {
    condition = (
      length(azurerm_user_assigned_identity.workload) == 9 &&
      length(azurerm_federated_identity_credential.workload) == 9 &&
      alltrue([for k, i in azurerm_user_assigned_identity.workload : i.name == "id-agtevt-${k}"])
    )
    error_message = "Nine identities named id-<base>-<key>, one federation each."
  }
  assert {
    condition = { for k, f in azurerm_federated_identity_credential.workload : k => f.subject } == {
      "gateway"        = "system:serviceaccount:agentgateway-system:ai-gateway"
      "gateway-public" = "system:serviceaccount:agentgateway-system:public-gateway"
      "kagent"         = "system:serviceaccount:kagent:keyvault-reader"
      "substrate"      = "system:serviceaccount:ate-system:keyvault-reader"
      "db-prep"        = "system:serviceaccount:kagent:db-prep"
      "librechat"      = "system:serviceaccount:librechat:keyvault-reader"
      "agentregistry"  = "system:serviceaccount:agentregistry:keyvault-reader"
      "portal"         = "system:serviceaccount:portal:oauth2-proxy"
      "grafana"        = "system:serviceaccount:monitoring:kps-grafana"
    }
    error_message = "Each federation must trust exactly its own namespace and service account."
  }
  assert {
    condition = alltrue([
      for f in azurerm_federated_identity_credential.workload :
      f.issuer == var.oidc_issuer_url && f.audience == tolist(["api://AzureADTokenExchange"])
    ])
    error_message = "Federations must trust the cluster issuer with the token exchange audience."
  }
  assert {
    condition = (
      length(output.workload_identities) == 9 &&
      output.workload_identities["db-prep"].name == "id-agtevt-db-prep"
    )
    error_message = "workload_identities must expose the real name of each managed identity."
  }
}

# A second service account on an identity: a separate credential, so that the
# address and the name of the first one do not move.
run "additional_federations" {
  command = plan

  # The ID of an identity is computed: give db-prep, the PostgreSQL
  # administrator, a known one to prove which identity the federation is on.
  override_resource {
    target          = azurerm_user_assigned_identity.workload["db-prep"]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-agtevt-db-prep"
    }
  }

  assert {
    condition = { for k, f in azurerm_federated_identity_credential.additional : k => "${f.name} ${f.subject}" } == {
      "db-prep-agentregistry" = "fic-db-prep-agentregistry system:serviceaccount:agentregistry:db-prep"
    }
    error_message = "Each additional federation must trust exactly its own namespace and service account."
  }
  assert {
    condition = alltrue([
      for f in azurerm_federated_identity_credential.additional :
      f.issuer == var.oidc_issuer_url && f.audience == tolist(["api://AzureADTokenExchange"])
    ])
    error_message = "Additional federations must trust the cluster issuer with the token exchange audience."
  }
  assert {
    condition     = azurerm_federated_identity_credential.workload["db-prep"].name == "fic-db-prep"
    error_message = "The existing db-prep federation must keep its name."
  }
  assert {
    condition     = azurerm_federated_identity_credential.additional["db-prep-agentregistry"].user_assigned_identity_id == azurerm_user_assigned_identity.workload["db-prep"].id
    error_message = "The additional federation must be attached to the db-prep identity."
  }
  assert {
    condition = output.federated_subjects["db-prep"] == toset([
      "system:serviceaccount:kagent:db-prep",
      "system:serviceaccount:agentregistry:db-prep",
    ])
    error_message = "federated_subjects must list both subjects of db-prep."
  }
}

run "entra_applications" {
  command = plan

  assert {
    condition = (
      azuread_application.gateway_api.display_name == "agentgateway-api-agtevt" &&
      azuread_application.librechat.display_name == "librechat-agtevt" &&
      azuread_application.portal[0].display_name == "portal-agtevt"
    )
    error_message = "The three applications are named after the base."
  }
  assert {
    condition = alltrue([
      for a in [azuread_application.gateway_api, azuread_application.librechat, azuread_application.portal[0]] :
      a.sign_in_audience == "AzureADMyOrg"
    ])
    error_message = "Every application must be single tenant."
  }
  assert {
    condition = alltrue([
      for s in [azuread_service_principal.gateway_api, azuread_service_principal.librechat, azuread_service_principal.portal[0]] :
      s.app_role_assignment_required
    ])
    error_message = "Every application must require an assignment."
  }
  assert {
    condition = (
      azuread_application.gateway_api.api[0].requested_access_token_version == 2 &&
      one(azuread_application.gateway_api.api[0].oauth2_permission_scope).value == "agents.invoke" &&
      azuread_application_identifier_uri.gateway_api.identifier_uri == "api://aaaaaaaa-0000-0000-0000-000000000002" &&
      azuread_application_pre_authorized.azure_cli.authorized_client_id == "04b07795-8ddb-461a-bbee-02f9e1bf7b46"
    )
    error_message = "Gateway API: v2 tokens, scope agents.invoke, URI api://<clientId>, Azure CLI pre-authorised."
  }
  assert {
    condition     = contains([for r in azuread_application.librechat.required_resource_access : r.resource_app_id], "aaaaaaaa-0000-0000-0000-000000000002")
    error_message = "LibreChat must request the gateway API scope."
  }
}

run "redirects_and_credentials" {
  command = plan

  assert {
    condition     = azuread_application.librechat.web[0].redirect_uris == toset(["https://events.example.org/oauth/openid/callback"])
    error_message = "A published LibreChat keeps a single redirect URI, on its own domain."
  }
  assert {
    condition = azuread_application.portal[0].web[0].redirect_uris == toset([
      "https://grafana.events.example.org/oauth2/callback",
      "https://kagent.events.example.org/oauth2/callback",
      "https://registry.events.example.org/oauth2/callback",
    ])
    error_message = "The portal must redirect to grafana, kagent and registry only."
  }
  assert {
    condition = (
      azuread_application_federated_identity_credential.portal[0].application_id == azuread_application.portal[0].id &&
      azuread_application_federated_identity_credential.portal[0].subject == "system:serviceaccount:portal:oauth2-proxy" &&
      azuread_application_federated_identity_credential.portal[0].issuer == var.oidc_issuer_url &&
      azuread_application_federated_identity_credential.portal[0].audiences == tolist(["api://AzureADTokenExchange"])
    )
    error_message = "oauth2-proxy signs in with its service account token, not with a secret."
  }
  # A plan cannot assert that a resource is absent, so the source is read too.
  assert {
    condition = (
      azuread_application_password.librechat.application_id == azuread_application.librechat.id &&
      length(regexall("resource \"azuread_application_password\"", file("main.tf"))) == 1
    )
    error_message = "LibreChat holds the only client secret: none for the portal or the gateway API."
  }
}

run "one_assignment_per_principal_and_app" {
  command = plan

  assert {
    condition = toset([
      for a in azuread_app_role_assignment.people : "${a.principal_object_id} ${a.resource_object_id} ${a.app_role_id}"
      ]) == toset([
      for sp in ["aaaaaaaa", "bbbbbbbb", "cccccccc"] :
      "33333333-3333-3333-3333-333333333333 ${sp}-0000-0000-0000-000000000003 00000000-0000-0000-0000-000000000000"
    ])
    error_message = "An authorised principal gets default access to each of the three applications."
  }
}

# Assignment is required on the apps, so users cannot consent for themselves.
run "tenant_wide_consent" {
  command = plan

  assert {
    condition = (
      azuread_service_principal_delegated_permission_grant.librechat_gateway.service_principal_object_id == "bbbbbbbb-0000-0000-0000-000000000003" &&
      azuread_service_principal_delegated_permission_grant.librechat_gateway.resource_service_principal_object_id == "aaaaaaaa-0000-0000-0000-000000000003" &&
      azuread_service_principal_delegated_permission_grant.librechat_gateway.claim_values == toset(["agents.invoke"])
    )
    error_message = "LibreChat must be granted agents.invoke on the gateway API."
  }
  assert {
    condition = (
      azuread_service_principal_delegated_permission_grant.librechat_graph.service_principal_object_id == "bbbbbbbb-0000-0000-0000-000000000003" &&
      azuread_service_principal_delegated_permission_grant.librechat_graph.resource_service_principal_object_id == "99999999-0000-0000-0000-000000000003" &&
      azuread_service_principal_delegated_permission_grant.librechat_graph.claim_values == toset(["openid", "profile", "email", "offline_access"])
    )
    error_message = "LibreChat must be granted the Graph scopes it requests."
  }
  assert {
    condition = (
      length(azuread_service_principal_delegated_permission_grant.portal_graph) == 1 &&
      azuread_service_principal_delegated_permission_grant.portal_graph[0].service_principal_object_id == "cccccccc-0000-0000-0000-000000000003" &&
      azuread_service_principal_delegated_permission_grant.portal_graph[0].resource_service_principal_object_id == "99999999-0000-0000-0000-000000000003" &&
      azuread_service_principal_delegated_permission_grant.portal_graph[0].claim_values == toset(["openid", "profile", "email"])
    )
    error_message = "The portal must be granted the Graph scopes it requests."
  }
  # Tenant wide: a grant for one user would leave the others locked out.
  assert {
    condition = alltrue([
      for g in concat(
        [azuread_service_principal_delegated_permission_grant.librechat_gateway, azuread_service_principal_delegated_permission_grant.librechat_graph],
        azuread_service_principal_delegated_permission_grant.portal_graph,
      ) : g.user_object_id == null
    ])
    error_message = "The grants must be tenant wide."
  }
  # The claims match what each app requests, scope for scope.
  assert {
    condition = (
      length(flatten([for r in azuread_application.librechat.required_resource_access : r.resource_access[*].id])) == 5 &&
      length(flatten([for r in azuread_application.portal[0].required_resource_access : r.resource_access[*].id])) == 3
    )
    error_message = "A scope requested by an app has no matching grant."
  }
}

run "three_grants" {
  command = plan

  assert {
    condition = (
      azuread_service_principal_delegated_permission_grant.librechat_graph.claim_values != null &&
      length(regexall("resource \"azuread_service_principal_delegated_permission_grant\"", file("main.tf"))) == 3
    )
    error_message = "Exactly three delegated permission grants."
  }
}

run "current_principal_is_assigned_too" {
  command = plan

  variables {
    assign_current_principal = true
  }

  assert {
    condition = (
      length(azuread_app_role_assignment.people) == 6 &&
      length([for a in azuread_app_role_assignment.people : a if a.principal_object_id == "22222222-2222-2222-2222-222222222222"]) == 3
    )
    error_message = "The identity running Terraform is added on each application."
  }
}

run "nothing_public" {
  command = plan

  variables {
    public_hosts = null
  }

  assert {
    condition     = azuread_application.librechat.web[0].redirect_uris == toset(["http://localhost:3080/oauth/openid/callback"])
    error_message = "Without public hosts, LibreChat is reached by port-forward."
  }
  assert {
    condition = (
      length(azuread_application.portal) == 0 &&
      length(azuread_application_federated_identity_credential.portal) == 0 &&
      length(azuread_service_principal.portal) == 0 &&
      output.portal_client_id == null &&
      length(azuread_app_role_assignment.people) == 2
    )
    error_message = "Without public hosts there is no portal."
  }
  # Two grants left, both LibreChat's.
  assert {
    condition = (
      length(azuread_service_principal_delegated_permission_grant.portal_graph) == 0 &&
      azuread_service_principal_delegated_permission_grant.librechat_gateway.claim_values == toset(["agents.invoke"]) &&
      length(azuread_service_principal_delegated_permission_grant.librechat_graph.claim_values) == 4
    )
    error_message = "Without public hosts only the two LibreChat grants remain."
  }
}

run "outputs" {
  command = plan

  assert {
    condition = (
      output.entra_issuer == "https://login.microsoftonline.com/11111111-1111-1111-1111-111111111111/v2.0" &&
      output.entra_jwks_uri == "https://login.microsoftonline.com/11111111-1111-1111-1111-111111111111/discovery/v2.0/keys"
    )
    error_message = "Issuer and JWKS must be the v2.0 endpoints of the tenant."
  }
  assert {
    condition = (
      output.gateway_api_client_id == "aaaaaaaa-0000-0000-0000-000000000002" &&
      output.gateway_api_audience == "aaaaaaaa-0000-0000-0000-000000000002" &&
      output.gateway_scope == "api://aaaaaaaa-0000-0000-0000-000000000002/agents.invoke" &&
      output.librechat_client_id == "bbbbbbbb-0000-0000-0000-000000000002" &&
      output.portal_client_id == "cccccccc-0000-0000-0000-000000000002"
    )
    error_message = "Client IDs, audience and scope must come from the right applications."
  }
}

run "nobody_could_sign_in_is_refused" {
  command = plan

  variables {
    authorized_principal_object_ids = []
  }

  expect_failures = [azuread_service_principal.gateway_api]
}
