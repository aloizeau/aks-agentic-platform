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

  # Imposed by the upstream charts and by the federated identities of phase 1.
  kagent_namespace    = "kagent"
  substrate_namespace = "ate-system"
  podcert_namespace   = "podcertificate-controller-system"
  portal_namespace    = "portal"

  # Imposed by the federated identity of Grafana.
  monitoring_namespace = "monitoring"

  # Release of the oauth2-proxy in front of Grafana, the only one its network
  # policy lets in.
  grafana_proxy_instance = "oauth2-proxy-grafana"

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

  kagent_host  = try(local.public_hosts.kagent, null)
  grafana_host = try(local.public_hosts.grafana, null)
  # tflint-ignore: terraform_unused_declarations # Read once the registry is installed.
  registry_host = try(local.public_hosts.registry, null)
}
