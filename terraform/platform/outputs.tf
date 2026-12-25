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
