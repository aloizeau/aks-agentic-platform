locals {
  azure = data.terraform_remote_state.azure.outputs
  kube  = data.azurerm_kubernetes_cluster.this.kube_admin_config[0]

  # null: nothing public. The attribute is missing then, hence try.
  public_hosts = try(local.azure.public_hosts, null)

  # Imposed by phase 1: the federated identity of the internal gateway trusts
  # this namespace and this name. agentgateway names the proxy Service after
  # its Gateway.
  gateway_namespace = "agentgateway-system"
  gateway_name      = "ai-gateway"
  gateway_base_url  = "http://${local.gateway_name}.${local.gateway_namespace}.svc.cluster.local/v1"
  # The agents of kagent, as MCP tools, on the same gateway.
  gateway_mcp_url = "http://${local.gateway_name}.${local.gateway_namespace}.svc.cluster.local/mcp"

  # Imposed by the upstream charts and by the federated identities of phase 1.
  kagent_namespace    = "kagent"
  substrate_namespace = "ate-system"
  podcert_namespace   = "podcertificate-controller-system"
  portal_namespace    = "portal"

  # Release of the oauth2-proxy in front of the kagent UI, the only one its
  # network policy lets in.
  kagent_proxy_instance = "oauth2-proxy-kagent"

  # Imposed by the federated identity of Grafana.
  monitoring_namespace = "monitoring"

  # The Prometheus object of the release kps. The Prometheus operator puts this
  # name in a label of its pods, by which the network policies know them.
  prometheus_name = "kps-kube-prometheus-stack-prometheus"

  # Release of the oauth2-proxy in front of Grafana, the only one its network
  # policy lets in.
  grafana_proxy_instance = "oauth2-proxy-grafana"

  # Imposed by the federated identities of the registry.
  registry_namespace = "agentregistry"
  registry_url       = "http://agentregistry.${local.registry_namespace}.svc.cluster.local:12121"

  # Releases of its oauth2-proxy and of its catalogue, the only ones its network
  # policy lets in.
  registry_proxy_instance   = "oauth2-proxy-registry"
  registry_catalog_instance = "registry-catalog"

  # The model KAITO serves. KAITO names the Service after the Workspace, a DNS
  # label. null: no such model.
  local_model_namespace = "local-model"
  kaito_workspace       = var.kaito_model == null ? null : trim(replace(lower(var.kaito_model.name), "/[^a-z0-9]+/", "-"), "-")
  kaito_base_url        = var.kaito_model == null ? null : "http://${local.kaito_workspace}.${local.local_model_namespace}.svc.cluster.local/v1"

  # Given to both substrate and substrate-atelet: they must match.
  substrate_preview = ["PerTemplateSnapshotLocation", "GoldenEgressPolicy"]

  # The RustFS keys as atelet reads them, a name the kagent CLI uses too.
  rustfs_secret_name = "kagent-rustfs-credentials"

  # Identity of the kagent controller, from its pod certificate.
  kagent_controller_spiffe_id = "spiffe://cluster.local/ns/${local.kagent_namespace}/sa/kagent-controller"

  # Issuer of the JWTs Substrate signs for the agents.
  substrate_issuer = "https://idp.ate-system.svc"

  # One token audience per agent: the gateway limits each agent on it.
  agent_audiences = { for name in keys(var.agents) : name => "agent-${name}" if var.kagent_enabled }

  kagent_host   = try(local.public_hosts.kagent, null)
  grafana_host  = try(local.public_hosts.grafana, null)
  registry_host = try(local.public_hosts.registry, null)
}
