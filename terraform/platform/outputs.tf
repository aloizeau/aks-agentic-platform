output "gateway_base_url" {
  description = "OpenAI-compatible URL of the internal gateway, from inside the cluster."
  value       = "http://${local.gateway_name}.${local.gateway_namespace}.svc.cluster.local/v1"
}

output "published_models" {
  description = "Model names callers send to the gateway."
  value = [
    for model in concat(local.foundry_models, local.local_models, local.scaleway_models) : model.publishedName
  ]
}
