# kagent and Agent Substrate. The namespaces are Terraform resources, not
# created by Helm: their labels must be set before anything runs in them.
# Order: agentgateway, namespaces, CRDs.
resource "kubernetes_namespace_v1" "kagent" {
  count = var.kagent_enabled ? 1 : 0

  metadata {
    name = local.kagent_namespace
    labels = {
      # The worker pods are privileged and run here.
      "pod-security.kubernetes.io/enforce" = "privileged"
      # The NetworkPolicy of the Substrate API admits these namespaces only.
      "ate.dev/api-access" = "true"
    }
  }
}

resource "kubernetes_namespace_v1" "substrate" {
  count = var.kagent_enabled ? 1 : 0

  metadata {
    name = local.substrate_namespace
    labels = {
      # atelet runs as root and mounts host paths.
      "pod-security.kubernetes.io/enforce" = "privileged"
    }
  }
}

resource "kubernetes_namespace_v1" "podcert" {
  count = var.kagent_enabled ? 1 : 0

  metadata {
    name = local.podcert_namespace
  }
}

resource "helm_release" "kagent_crds" {
  count = var.kagent_enabled ? 1 : 0

  name       = "kagent-crds"
  namespace  = local.kagent_namespace
  repository = "oci://ghcr.io/kagent-dev/kagent/helm"
  chart      = "kagent-crds"
  version    = "1.1.1"

  wait   = true
  atomic = true

  depends_on = [
    helm_release.agentgateway,
    kubernetes_namespace_v1.kagent,
    kubernetes_namespace_v1.substrate,
    kubernetes_namespace_v1.podcert,
  ]
}

resource "helm_release" "substrate_crds" {
  count = var.kagent_enabled ? 1 : 0

  name       = "substrate-crds"
  namespace  = local.substrate_namespace
  repository = "oci://ghcr.io/kagent-dev/substrate/helm"
  chart      = "substrate-crds"
  version    = "1.1.0"

  wait   = true
  atomic = true

  depends_on = [
    helm_release.agentgateway,
    kubernetes_namespace_v1.kagent,
    kubernetes_namespace_v1.substrate,
    kubernetes_namespace_v1.podcert,
  ]
}
