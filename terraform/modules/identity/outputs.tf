output "workload_identities" {
  description = "Managed identity of each workload: client_id goes in the azure.workload.identity/client-id ServiceAccount annotation."
  value = {
    for k, v in azurerm_user_assigned_identity.workload : k => {
      client_id    = v.client_id
      principal_id = v.principal_id
      name         = v.name
    }
  }
}

output "federated_subjects" {
  description = "Service account subjects each identity trusts."
  value = {
    for k in keys(var.workload_identities) : k => toset(concat(
      [azurerm_federated_identity_credential.workload[k].subject],
      [for a, f in var.additional_federations : azurerm_federated_identity_credential.additional[a].subject if f.identity == k],
    ))
  }
}

output "entra_issuer" {
  description = "v2.0 issuer. The gateway must match this exactly against the token's iss claim."
  value       = "https://login.microsoftonline.com/${var.tenant_id}/v2.0"
}

output "entra_jwks_uri" {
  description = "Signing keys of the tenant."
  value       = "https://login.microsoftonline.com/${var.tenant_id}/discovery/v2.0/keys"
}

output "gateway_api_client_id" {
  description = "Client ID of the gateway API application."
  value       = azuread_application.gateway_api.client_id
}

output "gateway_api_audience" {
  description = "Expected aud. With requested_access_token_version = 2 this is the client-ID GUID."
  value       = azuread_application.gateway_api.client_id
}

output "gateway_scope" {
  description = "Scope LibreChat requests."
  value       = "api://${azuread_application.gateway_api.client_id}/${local.agents_scope}"
}

output "librechat_client_id" {
  description = "Client ID of the LibreChat application."
  value       = azuread_application.librechat.client_id
}

output "librechat_client_secret" {
  description = "Client secret of the LibreChat application, valid 90 days."
  value       = azuread_application_password.librechat.value
  sensitive   = true
}

output "portal_client_id" {
  description = "Client ID of the application oauth2-proxy signs in with, or null when nothing is public."
  value       = one(azuread_application.portal[*].client_id)
}
