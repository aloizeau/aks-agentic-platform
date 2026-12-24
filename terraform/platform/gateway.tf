# cert-manager creates the ACME challenge route next to the Certificate, in the
# Gateway namespace, and the public Gateway takes routes from labelled namespaces
# only. Helm creates that namespace, so only the label is managed here.
resource "kubernetes_labels" "public_gateway_namespace" {
  count = local.public_hosts == null ? 0 : 1

  api_version = "v1"
  kind        = "Namespace"
  metadata {
    name = local.gateway_namespace
  }
  labels = { "agentic.io/public" = "true" }

  depends_on = [helm_release.agentgateway]
}

# The internal gateway: listener, models route, authentication, limits, metrics
# and prices. The models themselves come from another release. With public_hosts,
# also the public Gateway and its certificate issuer. With kagent_enabled, also
# the agents as callers of the models, and the MCP endpoint of kagent.
resource "helm_release" "gateway" {
  name      = "gateway"
  namespace = local.gateway_namespace
  chart     = "${path.module}/../../charts/gateway"
  version   = "0.3.1"

  values = concat(
    [yamlencode({
      tenantId           = local.azure.tenant_id
      gatewayApiAudience = local.azure.gateway_api_audience
      gatewayClientId    = local.azure.workload_identities["gateway"].client_id

      limits = {
        tokensPerUserPerHour     = var.token_limit_per_user_per_hour
        requestsPerUserPerMinute = var.request_limit_per_user_per_minute
      }

      metricsUserLabel = var.metrics_user_label
      modelPrices      = var.model_prices

      public = {
        enabled = local.public_hosts != null
        # try: the state drops null outputs, and coalesce rejects "" and null.
        chatHost              = try(coalesce(local.public_hosts.chat), "")
        publicIpName          = try(coalesce(local.azure.public_ip_name), "")
        publicIpResourceGroup = local.azure.resource_group_name
        acmeEmail             = try(coalesce(local.azure.acme_email), "")
        gatewayClientId       = local.azure.workload_identities["gateway-public"].client_id
      }
    })],
    # Merged over the values above: without kagent, the chart gets those alone.
    var.kagent_enabled ? [yamlencode({
      agents = {
        enabled           = true
        issuer            = local.substrate_issuer
        audiences         = values(local.agent_audiences)
        tokenLimitPerHour = var.agent_token_limit_per_hour
      }
      kagentMcp = {
        enabled                  = true
        host                     = "kagent-controller.${local.kagent_namespace}.svc.cluster.local"
        requestsPerUserPerMinute = var.mcp_request_limit_per_user_per_minute
      }
      public = { for name, host in { kagentHost = local.kagent_host } : name => host if host != null }
    })] : [],
  )

  wait   = true
  atomic = true

  # substrate publishes the keys that sign the tokens of the agents.
  depends_on = [
    helm_release.agentgateway,
    helm_release.substrate,
    kubernetes_labels.public_gateway_namespace,
  ]
}
