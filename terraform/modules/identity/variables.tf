variable "base" {
  description = "Name prefix of the identities and applications."
  type        = string
}

variable "location" {
  description = "Azure region of the managed identities."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group of the managed identities."
  type        = string
}

variable "tags" {
  description = "Tags applied to the managed identities."
  type        = map(string)
}

variable "oidc_issuer_url" {
  description = "OIDC issuer of the cluster, trusted by the federated credentials."
  type        = string
}

variable "tenant_id" {
  description = "Entra ID tenant that signs the users' tokens."
  type        = string
}

variable "workload_identities" {
  description = "Workloads needing an Azure identity, keyed by logical name."
  type = map(object({
    namespace       = string
    service_account = string
  }))
}

variable "additional_federations" {
  description = "Further namespace and service account pairs trusted by an identity of workload_identities (identity is its key), keyed by a logical name of their own."
  type = map(object({
    identity        = string
    namespace       = string
    service_account = string
  }))
  default = {}
}

variable "public_hosts" {
  description = "Public host names (chat, grafana, kagent, registry), or null when nothing is public."
  type        = map(string)
  default     = null
}

variable "authorized_principal_object_ids" {
  description = "Entra ID users or groups (object IDs) allowed to sign in to the gateway API, LibreChat and the portal, besides the identity running Terraform (assign_current_principal)."
  type        = set(string)
  default     = []
}

variable "assign_current_principal" {
  description = "Add the identity running Terraform to the people allowed to sign in. false in CI."
  type        = bool
  default     = true
}
