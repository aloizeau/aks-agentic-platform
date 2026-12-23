output "server_id" { value = azurerm_postgresql_flexible_server.this.id }
output "server_name" { value = azurerm_postgresql_flexible_server.this.name }
output "server_fqdn" { value = azurerm_postgresql_flexible_server.this.fqdn }

output "databases" {
  description = "Names of the databases created on the server."
  value       = [for name in var.databases : azurerm_postgresql_flexible_server_database.this[name].name]
}
