output "gateway_base_url" {
  description = "OpenAI-compatible URL of the internal gateway, from inside the cluster."
  value       = "http://${local.gateway_name}.${local.gateway_namespace}.svc.cluster.local/v1"
}
