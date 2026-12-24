output "resource_group_name" { value = azurerm_resource_group.this.name }
output "resource_group_id" { value = azurerm_resource_group.this.id }
output "location" { value = azurerm_resource_group.this.location }

output "vnet_id" { value = azurerm_virtual_network.this.id }
output "aks_subnet_id" { value = azurerm_subnet.aks.id }
output "postgres_subnet_id" { value = azurerm_subnet.postgres.id }

output "cluster_id" { value = azurerm_kubernetes_cluster.this.id }
output "cluster_name" { value = azurerm_kubernetes_cluster.this.name }

output "cluster_principal_id" {
  description = "Control plane (system-assigned) identity: needs Network Contributor to attach a static public IP outside the node resource group."
  value       = azurerm_kubernetes_cluster.this.identity[0].principal_id
}

output "oidc_issuer_url" {
  description = "https://{region}.oic.prod-aks.azure.com/{tenant}/{uuid} - the issuer Entra federates against."
  value       = azurerm_kubernetes_cluster.this.oidc_issuer_url
}

output "kubelet_object_id" { value = one(azurerm_kubernetes_cluster.this.kubelet_identity[*].object_id) }

output "acr_id" { value = azurerm_container_registry.this.id }
output "acr_login_server" { value = azurerm_container_registry.this.login_server }

output "public_ip_name" { value = try(azurerm_public_ip.gateway[0].name, null) }
output "public_ip_address" { value = try(azurerm_public_ip.gateway[0].ip_address, null) }

output "log_analytics_workspace_id" { value = azurerm_log_analytics_workspace.this.id }

# Entra ID is enabled on the API server: the Kubernetes and Helm providers use
# the local admin credentials (local accounts stay enabled).
output "kube_admin_config" {
  description = "Admin kubeconfig of the cluster: host, cluster_ca_certificate, client_certificate, client_key."
  value       = one(azurerm_kubernetes_cluster.this.kube_admin_config)
  sensitive   = true
}
