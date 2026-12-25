output "gateway_base_url" {
  description = "OpenAI-compatible URL of the internal gateway, from inside the cluster."
  value       = local.gateway_base_url
}

output "published_models" {
  description = "Model names callers send to the gateway."
  value       = local.published_models
}

output "agents" {
  description = "Names of the agents published with kagent. Empty when kagent_enabled is false."
  value       = [for name in keys(var.agents) : name if var.kagent_enabled]
}

output "monitoring_enabled" {
  description = "Whether Prometheus and Grafana are installed."
  value       = var.monitoring_enabled
}

output "grafana_host" {
  description = "Public host name of Grafana, behind the Entra ID sign-in. null when it has none."
  value       = try(local.uis["grafana"].host, null)
}

output "registry_host" {
  description = "Public host name of the registry, behind the Entra ID sign-in. null when it has none."
  value       = try(local.uis["registry"].host, null)
}

output "scaleway_published_name" {
  description = "Name callers send for the Scaleway model. null without scaleway_model."
  value       = try(local.scaleway_models[0].publishedName, null)
}

output "gpu_enabled" {
  description = "Whether the GPU node is asked for."
  value       = var.gpu_enabled
}

output "kaito_workspace" {
  description = "Name of the KAITO Workspace while the GPU is on, and of its Service. null without kaito_model."
  value       = local.kaito_workspace
}

output "local_model_namespace" {
  description = "Namespace of the KAITO Workspace. null without kaito_model."
  value       = var.kaito_model == null ? null : local.local_model_namespace
}

output "local_model_published_name" {
  description = "Name callers send for the model KAITO serves, GPU on or off. null without kaito_model."
  value       = var.kaito_model == null ? null : local.local_models[0].publishedName
}
