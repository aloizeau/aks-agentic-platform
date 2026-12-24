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
}
