provider "azurerm" {
  subscription_id = var.subscription_id

  # The state storage account is accessed with Entra ID, never with its keys.
  storage_use_azuread = true

  # A plan has no side effect on the subscription.
  resource_provider_registrations = "none"

  features {}
}

# Both providers use the admin certificate of the cluster phase 1 created. No
# resource is a kubernetes_manifest: every manifest goes through a local chart.
provider "kubernetes" {
  host                   = local.kube.host
  client_certificate     = base64decode(local.kube.client_certificate)
  client_key             = base64decode(local.kube.client_key)
  cluster_ca_certificate = base64decode(local.kube.cluster_ca_certificate)
}

provider "helm" {
  kubernetes = {
    host                   = local.kube.host
    client_certificate     = base64decode(local.kube.client_certificate)
    client_key             = base64decode(local.kube.client_key)
    cluster_ca_certificate = base64decode(local.kube.cluster_ca_certificate)
  }
}
