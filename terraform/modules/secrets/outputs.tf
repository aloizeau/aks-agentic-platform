output "key_vault_id" { value = azurerm_key_vault.this.id }
output "key_vault_name" { value = azurerm_key_vault.this.name }
output "key_vault_uri" { value = azurerm_key_vault.this.vault_uri }

output "secret_names" {
  description = "Names of the secrets of the vault."
  value = toset(concat(
    values(azurerm_key_vault_secret.generated)[*].name,
    values(azurerm_key_vault_secret.external)[*].name,
    values(azurerm_key_vault_secret.placeholder)[*].name,
  ))
}
