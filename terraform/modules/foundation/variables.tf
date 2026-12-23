variable "base" {
  description = "Name prefix of every resource (rg-<base>, aks-<base>, acr<base>)."
  type        = string
}

variable "location" {
  description = "Azure region of every resource."
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
}

variable "tenant_id" {
  description = "Entra ID tenant of the cluster's Kubernetes API authentication."
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes minor version of the cluster."
  type        = string
  default     = "1.37"
}

variable "aks_sku_tier" {
  description = "AKS control plane tier."
  type        = string
  default     = "Free"
}

variable "node_vm_size" {
  description = "VM size of every node of the pool."
  type        = string
  default     = "Standard_D4as_v5"
}

variable "node_count" {
  description = "Number of nodes when the cluster is created."
  type        = number
  default     = 3
}

variable "ai_toolchain_operator_enabled" {
  description = "Install the AKS AI toolchain operator add-on (KAITO)."
  type        = bool
}

variable "public_ip_enabled" {
  description = "Create the static public IP of the public Gateway (root variable public_exposure)."
  type        = bool
}

variable "aks_admin_group_object_ids" {
  description = "Entra ID groups bound to cluster-admin (empty: the admin kubeconfig only)."
  type        = list(string)
  default     = []
}

variable "admin_principal_object_id" {
  description = "Object ID of the identity running Terraform, granted full administration of the cluster (Kubernetes API and AKS resource). null: no assignment."
  type        = string
  default     = null
}

variable "api_server_authorized_ip_ranges" {
  description = "IP ranges allowed to reach the API server (empty: the whole internet)."
  type        = list(string)
  default     = []
}
