variable "base" {
  description = "Name prefix of every resource (psql-<base>, <base>.private.postgres.database.azure.com)."
  type        = string
}

variable "location" {
  description = "Azure region of the server."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group of the server and of its private DNS zone."
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
}

variable "vnet_id" {
  description = "Virtual network the private DNS zone is linked to."
  type        = string
}

variable "postgres_subnet_id" {
  description = "Subnet delegated to Microsoft.DBforPostgreSQL/flexibleServers, holding the server."
  type        = string
}

variable "tenant_id" {
  description = "Entra ID tenant of the server's authentication."
  type        = string
}

variable "entra_admin" {
  description = "Managed identity set as Entra ID administrator of the server (the identity of the database preparation Job)."
  type = object({
    object_id = string
    name      = string
  })
}

variable "sku_name" {
  description = "Compute SKU of the server."
  type        = string
  default     = "B_Standard_B1ms"
}

variable "postgres_version" {
  description = "PostgreSQL major version."
  type        = string
  default     = "17"
}

variable "storage_mb" {
  description = "Storage of the server, in MiB."
  type        = number
  default     = 32768
}

variable "databases" {
  description = "Databases created on the server."
  type        = list(string)
  default     = ["kagent", "agentregistry"]
}
