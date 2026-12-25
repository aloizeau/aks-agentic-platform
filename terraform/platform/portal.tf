# Sign-in with Entra ID in front of the admin UIs: public gateway, one
# oauth2-proxy per UI, the UI. kagent and the registry have no sign-in of their
# own, and Grafana trusts the name its proxy sends. Only for the UIs that are
# installed and have a public host: without one, phase 1 creates no portal
# application and portal_client_id is null.
locals {
  uis = {
    for name, ui in {
      kagent = var.kagent_enabled ? {
        host          = local.kagent_host
        cookie_secret = "oauth2-cookie-kagent"
        listener      = "https-kagent"
        upstream      = "http://kagent-ui.${local.kagent_namespace}.svc.cluster.local:8080"
        extra_args = {
          # The ID token, from which the kagent controller reads the user.
          "pass-authorization-header" = true
          # The UI expects 401 from its API, not a redirect to the sign-in page.
          "api-route" = "^/(api|a2a|mcp)"
        }
        # null: every HTTP method.
        methods = null
      } : null

      # Grafana reads the user in X-Forwarded-Preferred-Username, which
      # oauth2-proxy sends by default: it needs no token.
      grafana = var.monitoring_enabled ? {
        host          = local.grafana_host
        cookie_secret = "oauth2-cookie-grafana"
        listener      = "https-grafana"
        upstream      = "http://kps-grafana.${local.monitoring_namespace}.svc.cluster.local:80"
        extra_args    = {}
        methods       = null
      } : null

      # Whoever reaches the registry can write to it: users only read.
      registry = var.registry_enabled ? {
        host          = local.registry_host
        cookie_secret = "oauth2-cookie-registry"
        listener      = "https-registry"
        upstream      = local.registry_url
        extra_args    = {}
        methods       = ["GET", "HEAD"]
      } : null
    } : name => ui if try(ui.host, null) != null
  }

  # Nothing without a public host, nor with every UI turned off.
  portal_enabled = length(local.uis) > 0
}

resource "kubernetes_namespace_v1" "portal" {
  count = local.portal_enabled ? 1 : 0

  metadata {
    name = local.portal_namespace
    # The public Gateway takes routes from labelled namespaces only.
    labels = { "agentic.io/public" = "true" }
  }
}

# The ServiceAccount, the Secret and the route of each oauth2-proxy.
resource "helm_release" "portal" {
  count = local.portal_enabled ? 1 : 0

  name      = "portal"
  namespace = local.portal_namespace
  chart     = "${path.module}/../../charts/portal"
  version   = "0.2.0"

  values = [yamlencode({
    keyVaultUrl = local.azure.key_vault_uri
    tenantId    = local.azure.tenant_id
    # The managed identity reads Key Vault, the application signs users in.
    identityClientId    = local.azure.workload_identities["portal"].client_id
    applicationClientId = local.azure.portal_client_id
    uis = {
      for name, ui in local.uis : name => merge({
        host             = ui.host
        cookieSecretName = ui.cookie_secret
        listener         = ui.listener
        service          = "oauth2-proxy-${name}"
      }, ui.methods == null ? {} : { methods = ui.methods })
    }
  })]

  wait   = true
  atomic = true

  depends_on = [
    helm_release.external_secrets,
    helm_release.gateway,
    kubernetes_namespace_v1.portal,
  ]
}

moved {
  from = helm_release.oauth2_proxy_kagent[0]
  to   = helm_release.oauth2_proxy["kagent"]
}

resource "helm_release" "oauth2_proxy" {
  for_each = local.uis

  # Also the name of the Service, which the route of the portal chart targets,
  # and the label by which the network policies of the kagent UI, Grafana and
  # the registry know their proxy.
  name       = "oauth2-proxy-${each.key}"
  namespace  = local.portal_namespace
  repository = "https://oauth2-proxy.github.io/manifests"
  chart      = "oauth2-proxy"
  version    = "10.7.4"

  values = [yamlencode({
    config = {
      existingSecret     = "oauth2-proxy-${each.key}"
      requiredSecretKeys = ["client-id", "cookie-secret"]
      # No configuration file: the chart would write its own email_domains and
      # upstreams there. The flags below are the whole configuration.
      forceLegacyConfig = false
    }

    # Created by the portal chart. The label makes the workload identity webhook
    # project the token oauth2-proxy presents instead of a client secret, in a
    # volume of its own: the token for the Kubernetes API, unused, stays out.
    serviceAccount = { enabled = false, name = "oauth2-proxy", automountServiceAccountToken = false }
    podLabels      = { "azure.workload.identity/use" = "true" }

    extraArgs = merge({
      provider                        = "entra-id"
      "entra-id-federated-token-auth" = true
      "oidc-issuer-url"               = "https://login.microsoftonline.com/${local.azure.tenant_id}/v2.0"
      "redirect-url"                  = "https://${each.value.host}/oauth2/callback"
      scope                           = "openid profile email"
      "code-challenge-method"         = "S256"
      "skip-provider-button"          = true

      # The check of the nonce is off by default.
      "insecure-oidc-skip-nonce" = false

      # Entra ID decides who may sign in: the application requires an assignment.
      "email-domain" = "*"
      # oauth2-proxy refuses a user without an e-mail, and Entra ID gives that
      # claim only to accounts that have one. This one is always there.
      "oidc-email-claim" = "preferred_username"

      upstream = each.value.upstream

      # Forwarded headers count only from pods: the public gateway is one.
      "reverse-proxy"    = true
      "trusted-proxy-ip" = data.azurerm_kubernetes_cluster.this.network_profile[0].pod_cidr

      # Shorter than the ID token, about an hour, which kagent refuses once
      # expired. No refresh token: the user signs in again, silently.
      "cookie-expire"   = "55m"
      "cookie-secure"   = true
      "cookie-samesite" = "lax"
    }, each.value.extra_args)

    resources = { requests = { cpu = "10m", memory = "64Mi" } }
  })]

  # Helm does not wait for an ExternalSecret: the pod waits for its Secret, then
  # starts. If a first install times out, look at the ExternalSecret first
  # (kubectl get externalsecret -n portal).
  wait    = true
  atomic  = true
  timeout = 600

  # Terraform orders the whole resource, not each instance: every proxy waits for
  # every UI listed here. The registry is left out, so that its failure does not
  # withhold the others: its proxy starts without it and answers 502 until it is up.
  depends_on = [
    helm_release.portal,
    helm_release.kagent,
    helm_release.kps,
  ]
}
