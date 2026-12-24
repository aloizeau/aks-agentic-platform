# Read by the scripts and by the platform root (terraform/platform).
output "tenant_id" { value = data.azurerm_client_config.current.tenant_id }

output "resource_group_name" { value = module.foundation.resource_group_name }
output "cluster_name" { value = module.foundation.cluster_name }
output "node_resource_group_name" { value = local.node_resource_group_name }

output "key_vault_name" { value = module.secrets.key_vault_name }
output "key_vault_uri" { value = module.secrets.key_vault_uri }

output "postgres_server_name" { value = module.data.server_name }
output "postgres_fqdn" { value = module.data.server_fqdn }

output "public_ip_address" {
  description = "Static IP behind the public host names, null when nothing is public."
  value       = module.foundation.public_ip_address
}

output "public_ip_name" {
  description = "Name of that IP in the resource group, null when nothing is public."
  value       = module.foundation.public_ip_name
}

output "acme_email" {
  description = "Let's Encrypt contact, null when nothing is public."
  value       = var.public_exposure == null ? null : var.public_exposure.acme_email
}

output "public_hosts" {
  description = "Public host names (chat, grafana, kagent, registry), null when nothing is public."
  value       = local.public_hosts
}

output "models" {
  description = "Enabled model deployments, keyed by alias."
  value       = module.ai.models
}

output "foundry_account_name" { value = module.ai.foundry_account_name }
output "foundry_project_name" { value = module.ai.foundry_project_name }

output "gpu_enabled" { value = var.gpu_enabled }
output "gpu_instance_type" { value = var.gpu_instance_type }

output "workload_identities" {
  description = "client_id, principal_id and name of the managed identity of each workload."
  value       = module.identity.workload_identities
}

output "gateway_api_audience" {
  description = "aud claim the gateway expects."
  value       = module.identity.gateway_api_audience
}

output "gateway_scope" {
  description = "Scope LibreChat requests on the gateway API."
  value       = module.identity.gateway_scope
}

output "librechat_client_id" { value = module.identity.librechat_client_id }

output "portal_client_id" {
  description = "Client ID oauth2-proxy signs in with, null when nothing is public."
  value       = module.identity.portal_client_id
}

output "location" {
  description = "Region of everything except Foundry."
  value       = module.foundation.location
}

output "foundry_location" {
  description = "Region of the Foundry account and its model deployments."
  value       = module.ai.location
}
