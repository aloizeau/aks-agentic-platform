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

# What the kagent CLI does outside Helm: certificate authorities, PostgreSQL
# roles, connection Secrets. Everything of kagent and Substrate comes after it.
resource "helm_release" "kagent_bootstrap" {
  count = var.kagent_enabled ? 1 : 0

  name      = "kagent-bootstrap"
  namespace = local.kagent_namespace
  chart     = "${path.module}/../../charts/kagent-bootstrap"
  version   = "0.1.0"

  values = [yamlencode({
    keyVaultUrl = local.azure.key_vault_uri
    tenantId    = local.azure.tenant_id
    clientIds = {
      kagent    = local.azure.workload_identities["kagent"].client_id
      substrate = local.azure.workload_identities["substrate"].client_id
      dbPrep    = local.azure.workload_identities["db-prep"].client_id
    }
    clusterIssuer = data.azurerm_kubernetes_cluster.this.oidc_issuer_url
    postgres = {
      host = local.azure.postgres_fqdn
      # The administrator of the server is this identity, under its name.
      adminUser = local.azure.workload_identities["db-prep"].name
    }
  })]

  # The next releases need what the two Jobs create. If one fails, atomic removes
  # it with its logs: read them while Terraform waits (kubectl logs -n ate-system
  # or -n kagent, Jobs substrate-pki-* and db-prep-*).
  wait          = true
  wait_for_jobs = true
  atomic        = true
  timeout       = 600

  depends_on = [
    helm_release.external_secrets,
    helm_release.kagent_crds,
    helm_release.substrate_crds,
    kubernetes_namespace_v1.kagent,
    kubernetes_namespace_v1.substrate,
    kubernetes_namespace_v1.podcert,
  ]
}
