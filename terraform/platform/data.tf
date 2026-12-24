# Outputs of phase 1 (terraform/), read from its state.
data "terraform_remote_state" "azure" {
  backend = "azurerm"

  config = {
    resource_group_name  = var.state_resource_group
    storage_account_name = var.state_storage_account
    container_name       = var.state_container
    key                  = "agentic-platform.tfstate"
    use_azuread_auth     = true
  }
}

data "azurerm_kubernetes_cluster" "this" {
  name                = local.azure.cluster_name
  resource_group_name = local.azure.resource_group_name
}
