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
# roles, connection Secrets. Also the network policies of kagent, which must
# exist before its controller. Everything of kagent and Substrate comes after it.
resource "helm_release" "kagent_bootstrap" {
  count = var.kagent_enabled ? 1 : 0

  name      = "kagent-bootstrap"
  namespace = local.kagent_namespace
  chart     = "${path.module}/../../charts/kagent-bootstrap"
  version   = "0.1.4"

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
    callers = {
      portalNamespace  = local.portal_namespace
      proxyInstance    = local.kagent_proxy_instance
      gatewayNamespace = local.gateway_namespace
      gatewayName      = local.gateway_name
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

# RustFS keeps the snapshots of the agents. The substrate chart takes its two keys
# as plain values only, and atelet reads them from a Secret: both come from here.
# Unlike the other generated secrets they are in the state (see SECURITY.md):
# the mocked providers of terraform test cannot simulate an ephemeral resource.
resource "random_password" "rustfs_access_key" {
  count = var.kagent_enabled ? 1 : 0

  length  = 32
  special = false
}

resource "random_password" "rustfs_secret_key" {
  count = var.kagent_enabled ? 1 : 0

  length  = 32
  special = false
}

resource "kubernetes_secret_v1" "rustfs_credentials" {
  count = var.kagent_enabled ? 1 : 0

  metadata {
    name      = local.rustfs_secret_name
    namespace = local.substrate_namespace
  }

  data = {
    AWS_ACCESS_KEY_ID     = random_password.rustfs_access_key[0].result
    AWS_SECRET_ACCESS_KEY = random_password.rustfs_secret_key[0].result
  }

  depends_on = [kubernetes_namespace_v1.substrate]
}

# Agent Substrate, in the order of `kagent install`: the pod certificate signer,
# atelet, then the control plane.
resource "helm_release" "substrate_podcert" {
  count = var.kagent_enabled ? 1 : 0

  name       = "substrate-podcert"
  namespace  = local.podcert_namespace
  repository = "oci://ghcr.io/kagent-dev/substrate/helm"
  chart      = "substrate-podcert"
  version    = "1.1.0"

  wait    = true
  atomic  = true
  timeout = 600

  depends_on = [helm_release.kagent_bootstrap]
}

# Its own chart: the one inside substrate is deprecated.
resource "helm_release" "substrate_atelet" {
  count = var.kagent_enabled ? 1 : 0

  name       = "substrate-atelet"
  namespace  = local.substrate_namespace
  repository = "oci://ghcr.io/kagent-dev/substrate/helm"
  chart      = "substrate-atelet"
  version    = "1.1.0"

  values = [yamlencode({
    preview = local.substrate_preview
    objectStore = {
      backend           = "s3"
      endpoint          = "http://rustfs.${local.substrate_namespace}.svc:9000"
      region            = "us-east-1"
      pathStyle         = true
      credentialsSecret = local.rustfs_secret_name
    }
  })]

  wait    = true
  atomic  = true
  timeout = 600

  depends_on = [
    helm_release.substrate_podcert,
    kubernetes_secret_v1.rustfs_credentials,
  ]
}

resource "helm_release" "substrate" {
  count = var.kagent_enabled ? 1 : 0

  name       = "substrate"
  namespace  = local.substrate_namespace
  repository = "oci://ghcr.io/kagent-dev/substrate/helm"
  chart      = "substrate"
  version    = "1.1.0"

  # What the kagent CLI sets and the chart does not default to.
  values = [yamlencode({
    preview = local.substrate_preview
    ateApi = {
      authorization = {
        bootstrapOwners = [
          local.kagent_controller_spiffe_id,
          "system:serviceaccount:${local.substrate_namespace}:ate-client",
        ]
      }
    }
    atenetRouter       = { ingressAllowedSPIFFEIDs = [local.kagent_controller_spiffe_id] }
    atenetEgress       = { serviceDNSHostname = "*.${local.kagent_namespace}.svc" }
    credentialProvider = { namespacePolicies = [{ atespace = local.kagent_namespace, allowedNamespaces = [local.kagent_namespace] }] }
    atelet             = { enabled = false }
    rustfs             = { enabled = true, storageSize = "5Gi" }
  })]

  set_sensitive = [
    { name = "rustfs.accessKey", value = random_password.rustfs_access_key[0].result, type = "string" },
    { name = "rustfs.secretKey", value = random_password.rustfs_secret_key[0].result, type = "string" },
  ]

  # The Job that creates the snapshot bucket is waited for too.
  wait          = true
  wait_for_jobs = true
  atomic        = true
  timeout       = 600

  depends_on = [helm_release.substrate_atelet]
}

# The controller, the UI, the read-only Kubernetes tools and the pool of workers.
resource "helm_release" "kagent" {
  count = var.kagent_enabled ? 1 : 0

  name       = "kagent"
  namespace  = local.kagent_namespace
  repository = "oci://ghcr.io/kagent-dev/kagent/helm"
  chart      = "kagent"
  version    = "1.1.1"

  values = [yamlencode({
    # What the kagent CLI sets and the chart does not default to.
    controller = { substrateClientCertificate = { enabled = true } }
    config = {
      # The controller trusts the bearer token it gets, without verifying it: the
      # network policies of kagent-bootstrap are what protects it. oid is the
      # same for one person in LibreChat and in the UI, sub is not.
      server = { auth = { mode = "trusted-proxy", userIdClaim = "oid" } }
      substrate = {
        apiEndpoint = "dns:///api.${local.substrate_namespace}.svc:443"
        routerUrl   = "https://atenet-router.${local.substrate_namespace}.svc:443"
      }
      # Substrate opens the whole tool server to an agent that uses one of its
      # tools: from a shell, it could call them all, pod logs included. Its other
      # built-in tools stay inside its sandbox. No agent here needs a shell.
      runtimeDefaults = { builtinTools = { disableBash = true } }
    }
    substrateWorkerPool = {
      create      = true
      workerImage = "ghcr.io/kagent-dev/substrate/ateworker-gvisor:v1.1.0"
      # None by default. The limits are the capacity shared by awake agents.
      template = {
        resources = {
          requests = { cpu = "250m", memory = "512Mi" }
          limits   = { cpu = "2", memory = "2Gi" }
        }
      }
    }

    # The agents chart brings the harness and one ModelConfig per agent. null
    # drops the default model, which needs an API key.
    harnesses = { enabled = false }
    providers = null
    examples  = { enabled = false }

    "kagent-tools" = {
      enabled = true
      # By default the server has every provider, and a shell. --read-only drops
      # the tools that write; readOnly below is about the Kubernetes role only.
      tools = { enabledTools = ["k8s"], args = ["--read-only"] }
      # Without readOnly, a cluster administrator role. Without ate-system: the
      # pod and Job specs there carry the RustFS keys in clear.
      rbac = {
        readOnly   = true
        namespaces = [local.kagent_namespace, local.gateway_namespace, local.librechat_namespace]
      }
    }

    ui = merge(
      { auth = { ssoRedirectPath = "/oauth2/start" } },
      { for name, host in { externalUrl = local.kagent_host } : name => "https://${host}" if host != null },
    )
    "oauth2-proxy" = { enabled = false }
  })]

  wait    = true
  atomic  = true
  timeout = 600

  # librechat_support creates the librechat namespace, where the tools get a Role.
  depends_on = [
    helm_release.kagent_bootstrap,
    helm_release.substrate,
    helm_release.librechat_support,
  ]
}

# The agents and what runs them.
resource "helm_release" "agents" {
  count = var.kagent_enabled ? 1 : 0

  name      = "agents"
  namespace = local.kagent_namespace
  chart     = "${path.module}/../../charts/agents"
  version   = "0.1.1"

  values = [yamlencode({
    gatewayBaseUrl = local.gateway_base_url
    agents = [
      for name, agent in var.agents : {
        name         = name
        description  = agent.description
        systemPrompt = agent.system_prompt
        # Empty for an unknown alias: the precondition below reports it.
        model    = lookup(local.published_name_by_alias, agent.model_alias, "")
        audience = local.agent_audiences[name]
        tools    = agent.tools
      }
    ]
  })]

  wait   = true
  atomic = true

  lifecycle {
    precondition {
      condition = alltrue([
        for agent in values(var.agents) : contains(keys(local.published_name_by_alias), agent.model_alias)
      ])
      error_message = format(
        "These agents call a model alias that the gateway does not publish: %s. Published aliases: %s.",
        join(", ", [
          for name, agent in var.agents : "${name} (${agent.model_alias})"
          if !contains(keys(local.published_name_by_alias), agent.model_alias)
        ]),
        join(", ", keys(local.published_name_by_alias)),
      )
    }
  }

  depends_on = [
    helm_release.kagent,
    helm_release.gateway,
    helm_release.models,
  ]
}
