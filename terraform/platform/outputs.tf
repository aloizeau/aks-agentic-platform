output "gateway_base_url" {
  description = "OpenAI-compatible URL of the internal gateway, from inside the cluster."
  value       = local.gateway_base_url
}

output "published_models" {
  description = "Model names callers send to the gateway."
  value       = local.published_models
}
