# LibreChat: a local chart for its Secrets and its public route, then the
# official chart. Its models all come from the internal gateway.
locals {
  # Imposed by phase 1: the librechat identity trusts this namespace.
  librechat_namespace = "librechat"
  librechat_chat_host = try(coalesce(local.public_hosts.chat), "")
  # localhost: a port-forward, the redirect URI phase 1 registers then.
  librechat_url = local.librechat_chat_host == "" ? "http://localhost:3080" : "https://${local.librechat_chat_host}"

  # A cheap model for conversation titles, else the first one published.
  librechat_title_model = concat(
    [for model in local.foundry_models : model.publishedName if model.name == "gpt-light-foundry"],
    local.published_models,
    [""],
  )[0]
}

resource "helm_release" "librechat_support" {
  name      = "librechat-support"
  namespace = local.librechat_namespace
  chart     = "${path.module}/../../charts/librechat-support"
  version   = "0.2.0"

  values = [yamlencode({
    keyVaultUrl      = local.azure.key_vault_uri
    tenantId         = local.azure.tenant_id
    identityClientId = local.azure.workload_identities["librechat"].client_id
    chatHost         = local.librechat_chat_host
  })]

  wait             = true
  atomic           = true
  create_namespace = true

  # The CRDs and webhook of External Secrets, and the HTTPRoute CRD.
  depends_on = [helm_release.external_secrets, helm_release.gateway_api_crds]
}

# The public Gateway takes routes from labelled namespaces only. The release
# above creates the namespace, so the label comes second: agentgateway watches
# namespaces and admits the route once the label is there.
resource "kubernetes_labels" "librechat_namespace" {
  count = local.public_hosts == null ? 0 : 1

  api_version = "v1"
  kind        = "Namespace"
  metadata {
    name = local.librechat_namespace
  }
  labels = { "agentic.io/public" = "true" }

  depends_on = [helm_release.librechat_support]
}

resource "helm_release" "librechat" {
  name       = "librechat"
  namespace  = local.librechat_namespace
  repository = "oci://ghcr.io/librechat-ai/librechat-chart"
  chart      = "librechat"
  version    = "3.2.4"

  values = [yamlencode({
    # The chart would name the Service librechat-librechat; the route expects
    # librechat.
    fullnameOverride = "librechat"

    global      = { librechat = { existingSecretName = "librechat-credentials-env" } }
    meilisearch = { auth = { existingMasterKeySecret = "librechat-meilisearch" } }
    mongodb = {
      auth = { existingSecret = "librechat-mongodb" }
      # ReadWriteOnce data volume, as for LibreChat below.
      updateStrategy = { type = "Recreate" }
    }

    librechat = {
      # A ConfigMap: nothing secret here.
      configEnv = {
        DOMAIN_CLIENT = local.librechat_url
        DOMAIN_SERVER = local.librechat_url

        # Entra ID only.
        ALLOW_EMAIL_LOGIN         = "false"
        ALLOW_REGISTRATION        = "false"
        ALLOW_SOCIAL_LOGIN        = "true"
        ALLOW_SOCIAL_REGISTRATION = "true"

        OPENID_ISSUER       = "https://login.microsoftonline.com/${local.azure.tenant_id}/v2.0"
        OPENID_CLIENT_ID    = local.azure.librechat_client_id
        OPENID_CALLBACK_URL = "/oauth/openid/callback"
        # Without the gateway scope Entra ID issues a token for Microsoft Graph.
        # offline_access: LibreChat refreshes the token.
        OPENID_SCOPE = "openid profile email offline_access ${local.azure.gateway_scope}"
        # Keep the user's token, for the calls to the gateway. Its audience is the
        # one the JWT policy of the gateway checks.
        OPENID_REUSE_TOKENS   = "true"
        OPENID_AUDIENCE       = local.azure.gateway_api_audience
        OPENID_AUTO_REDIRECT  = "true"
        OPENID_USERNAME_CLAIM = "preferred_username"
      }

      configYamlContent = templatefile("${path.module}/files/librechat.yaml.tftpl", {
        base_url    = local.gateway_base_url
        models      = local.published_models
        title_model = local.librechat_title_model
        # The agents, behind the same gateway as the models.
        kagent_enabled = var.kagent_enabled
        gateway_host   = "${local.gateway_name}.${local.gateway_namespace}.svc.cluster.local"
      })
    }

    # The volume of the images is ReadWriteOnce: the old pod must leave first.
    updateStrategy = { type = "Recreate" }

    ingress           = { enabled = false }
    librechat-rag-api = { enabled = false }
  })]

  # Helm does not wait for an ExternalSecret: the pods wait for their Secrets,
  # then start. If a first install times out, atomic uninstalls the release: look
  # at the ExternalSecrets (kubectl get externalsecret -n librechat).
  wait    = true
  atomic  = true
  timeout = 600

  # The agents, and the gateway route to them, before LibreChat lists them.
  depends_on = [helm_release.librechat_support, helm_release.agents]

  lifecycle {
    precondition {
      condition     = length(local.published_models) > 0
      error_message = "LibreChat needs at least one published model: enable a Foundry deployment in phase 1, or set kaito_model, local_model or scaleway_model."
    }
  }
}
