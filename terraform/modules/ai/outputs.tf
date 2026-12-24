output "foundry_account_id" { value = azurerm_cognitive_account.foundry.id }
output "foundry_account_name" { value = azurerm_cognitive_account.foundry.name }
output "location" { value = azurerm_cognitive_account.foundry.location }
output "foundry_project_name" { value = azurerm_cognitive_account_project.main.name }

output "models" {
  description = "Enabled deployments, keyed by alias."
  value = {
    for k, d in azurerm_cognitive_deployment.models : var.model_deployments[k].alias => {
      deployment = d.name
      model_name = d.model[0].name
      sku_name   = d.sku[0].name
    }
  }
}
