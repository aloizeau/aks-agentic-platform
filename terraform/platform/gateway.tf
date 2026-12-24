# The internal gateway: listener, models route, authentication, limits, metrics
# and prices. The models themselves come from another release.
resource "helm_release" "gateway" {
  name      = "gateway"
  namespace = local.gateway_namespace
  chart     = "${path.module}/../../charts/gateway"
  version   = "0.1.0"

  values = [yamlencode({
    tenantId           = local.azure.tenant_id
    gatewayApiAudience = local.azure.gateway_api_audience
    gatewayClientId    = local.azure.workload_identities["gateway"].client_id

    limits = {
      tokensPerUserPerHour     = var.token_limit_per_user_per_hour
      requestsPerUserPerMinute = var.request_limit_per_user_per_minute
    }

    metricsUserLabel = var.metrics_user_label
    modelPrices      = var.model_prices
  })]

  wait   = true
  atomic = true

  depends_on = [helm_release.agentgateway]
}
