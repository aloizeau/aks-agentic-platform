# agentregistry, the browsable catalogue of the agents and of their MCP server.
# It signs nobody in and has no read-only mode: a network policy lets in its
# oauth2-proxy and the catalogue Job alone, and its public route (portal.tf) lets
# through GET and HEAD alone.
resource "kubernetes_namespace_v1" "registry" {
  count = var.registry_enabled ? 1 : 0

  # Without the agentic.io/public label: no route may attach to the public
  # Gateway from here.
  metadata {
    name = local.registry_namespace
  }
}

# The PostgreSQL role, the connection Secret and the network policy, which must
# all exist before the server starts.
resource "helm_release" "registry_support" {
  count = var.registry_enabled ? 1 : 0

  name      = "registry-support"
  namespace = local.registry_namespace
  chart     = "${path.module}/../../charts/registry-support"
  version   = "0.1.0"

  values = [yamlencode({
    keyVaultUrl = local.azure.key_vault_uri
    tenantId    = local.azure.tenant_id
    clientIds = {
      agentregistry = local.azure.workload_identities["agentregistry"].client_id
      dbPrep        = local.azure.workload_identities["db-prep"].client_id
    }
    postgres = {
      host = local.azure.postgres_fqdn
      # The administrator of the server is this identity, under its name.
      adminUser = local.azure.workload_identities["db-prep"].name
    }
    callers = {
      portalNamespace = local.portal_namespace
      proxyInstance   = local.registry_proxy_instance
      catalogInstance = local.registry_catalog_instance
    }
  })]

  # If the Job fails, atomic removes it with its logs: read them while Terraform
  # waits (kubectl logs -n agentregistry, Job registry-db-prep-*).
  wait          = true
  wait_for_jobs = true
  atomic        = true
  timeout       = 600

  depends_on = [
    helm_release.external_secrets,
    kubernetes_namespace_v1.registry,
  ]
}

resource "helm_release" "agentregistry" {
  count = var.registry_enabled ? 1 : 0

  # Also the name of the Service and the label the network policy selects.
  name       = "agentregistry"
  namespace  = local.registry_namespace
  repository = "oci://ghcr.io/agentregistry-dev/agentregistry/charts"
  chart      = "agentregistry"
  # STOP before changing this, or anything that changes the pod: scale the
  # Deployment to 0 first. The connection limit of the PostgreSQL role leaves no
  # room for a second pod, and the chart always rolls: the upgrade would time out
  # and roll back. Steps in charts/README.md, section registry-support.
  version = "0.5.0"

  values = [yamlencode({
    # Index of server:v0.5.0 on ghcr.io. The chart then ignores the tag: change it
    # with every version, or the old server stays.
    image = { digest = "sha256:b27f0b8ebd2f79bacd93ff994962369a8b66adc22932d14e960a0a45c530ea72" }
    # The default is a PostgreSQL of its own, for development.
    database = {
      postgres = {
        type = "external"
        external = {
          secretRef = { name = "agentregistry-database", key = "AGENT_REGISTRY_DATABASE_URL" }
        }
      }
    }
    # The default is a cluster role that writes every Secret, for whoever reaches
    # the API. Only the deployments it could launch need it: none here.
    rbac = { enabled = false }
    # "0": no MCP listener, which would ask nobody for a token either.
    config = { agentRegistryMcpPort = "0" }
  })]

  wait    = true
  atomic  = true
  timeout = 600

  depends_on = [helm_release.registry_support]
}

# Its content: a Job sends the agents of this configuration. An agent removed
# from it stays in the registry (see charts/README.md).
resource "helm_release" "registry_catalog" {
  count = var.registry_enabled && var.kagent_enabled ? 1 : 0

  name      = local.registry_catalog_instance
  namespace = local.registry_namespace
  chart     = "${path.module}/../../charts/registry-catalog"
  version   = "0.1.0"

  values = [yamlencode({
    registryUrl = local.registry_url
    mcpUrl      = local.gateway_mcp_url
    agents      = [for name, agent in var.agents : { name = name, description = agent.description }]
  })]

  # The Job fails if the registry refuses one entry: read its logs while
  # Terraform waits (kubectl logs -n agentregistry, Job registry-catalog-*).
  wait          = true
  wait_for_jobs = true
  atomic        = true
  timeout       = 600

  depends_on = [
    helm_release.agentregistry,
    helm_release.agents,
  ]
}
