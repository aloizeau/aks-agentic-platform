# What the gateway and the applications stand on. Order: Gateway API CRDs (which
# cert-manager looks for only when it starts), then cert-manager and External
# Secrets, then the monitoring (monitoring.tf), then agentgateway. "wait" keeps
# the later resources from reaching the cert-manager and External Secrets webhooks
# before they answer.
resource "helm_release" "gateway_api_crds" {
  name      = "gateway-api-crds"
  namespace = "kube-system"
  chart     = "${path.module}/../../charts/gateway-api-crds"
  version   = "1.7.0"

  wait             = true
  atomic           = true
  create_namespace = true
}

resource "helm_release" "cert_manager" {
  name       = "cert-manager"
  namespace  = "cert-manager"
  repository = "oci://quay.io/jetstack/charts"
  chart      = "cert-manager"
  version    = "v1.22.0"

  values = [yamlencode({
    crds   = { enabled = true }
    config = { gatewayAPI = { enabled = true } }
  })]

  wait             = true
  atomic           = true
  create_namespace = true

  depends_on = [helm_release.gateway_api_crds]
}

resource "helm_release" "external_secrets" {
  name       = "external-secrets"
  namespace  = "external-secrets"
  repository = "oci://ghcr.io/external-secrets/charts"
  chart      = "external-secrets"
  version    = "3.0.0"

  wait             = true
  atomic           = true
  create_namespace = true

  depends_on = [helm_release.gateway_api_crds]
}

resource "helm_release" "agentgateway_crds" {
  name       = "agentgateway-crds"
  namespace  = local.gateway_namespace
  repository = "oci://ghcr.io/agentgateway/charts"
  chart      = "agentgateway-crds"
  version    = "v1.8.1"

  wait             = true
  atomic           = true
  create_namespace = true

  depends_on = [helm_release.cert_manager, helm_release.external_secrets]
}

resource "helm_release" "agentgateway" {
  name       = "agentgateway"
  namespace  = local.gateway_namespace
  repository = "oci://ghcr.io/agentgateway/charts"
  chart      = "agentgateway"
  version    = "v1.8.1"

  # Its PodMonitor and ServiceMonitor need the CRDs that kps installs.
  values = [yamlencode({
    monitoring = { enabled = var.monitoring_enabled }
  })]

  wait             = true
  atomic           = true
  create_namespace = true

  depends_on = [
    helm_release.agentgateway_crds,
    helm_release.kps,
  ]
}
