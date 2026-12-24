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

  # Read by the releases added next: drop each tflint-ignore with the first use.
  # Imposed by the upstream charts and by the federated identities of phase 1.
  kagent_namespace    = "kagent"
  substrate_namespace = "ate-system"
  podcert_namespace   = "podcertificate-controller-system"
  # tflint-ignore: terraform_unused_declarations
  portal_namespace = "portal"

  # Given to both substrate and substrate-atelet: they must match.
  substrate_preview = ["PerTemplateSnapshotLocation", "GoldenEgressPolicy"]

  # The RustFS keys as atelet reads them, a name the kagent CLI uses too.
  rustfs_secret_name = "kagent-rustfs-credentials"

  # Identity of the kagent controller, from its pod certificate.
  kagent_controller_spiffe_id = "spiffe://cluster.local/ns/${local.kagent_namespace}/sa/kagent-controller"

  # Issuer of the JWTs Substrate signs for the agents.
  # tflint-ignore: terraform_unused_declarations
  substrate_issuer = "https://idp.ate-system.svc"

  # One token audience per agent: the gateway limits each agent on it.
  # tflint-ignore: terraform_unused_declarations
  agent_audiences = { for name in keys(var.agents) : name => "agent-${name}" if var.kagent_enabled }

  # tflint-ignore: terraform_unused_declarations
  kagent_host = try(local.public_hosts.kagent, null)
}
