# -----------------------------------------------------------------------------
# Core
# -----------------------------------------------------------------------------
variable "subscription_id" {
  description = "Azure subscription ID the platform is deployed into."
  type        = string
}

# 10 characters at most also keeps the derived global names valid: Key Vault,
# the tightest, allows 24 characters for kv-<prefix>.
variable "name_prefix" {
  description = "Short prefix for all resource names. Lowercase alphanumeric, 3-10 chars."
  type        = string
  default     = "agtevt"

  validation {
    condition     = can(regex("^[a-z0-9]{3,10}$", var.name_prefix))
    error_message = "name_prefix must be 3-10 lowercase alphanumeric characters."
  }
}

variable "location" {
  description = "Azure region for everything except Foundry: cluster, network, database, vault, registry, logs."
  type        = string
  default     = "francecentral"
}

variable "ai_location" {
  description = "Azure region of the Foundry account and its model deployments. Kept apart from location because model availability and AKS capacity differ by region."
  type        = string
  default     = "swedencentral"
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default = {
    project   = "aks-agentic-platform"
    event     = "paris-2027-02"
    managedBy = "terraform"
    lifecycle = "ephemeral"
  }
}

# -----------------------------------------------------------------------------
# Access
# -----------------------------------------------------------------------------
variable "authorized_principal_object_ids" {
  description = "Entra ID users or groups (object IDs) allowed to sign in to the gateway API, LibreChat and the portal, besides the identity running Terraform."
  type        = set(string)
  default     = []
}

variable "aks_admin_group_object_ids" {
  description = "Entra ID groups bound to cluster-admin (empty: the admin kubeconfig and the identity running Terraform only)."
  type        = list(string)
  default     = []
}

variable "aks_api_authorized_ip_ranges" {
  description = "IP ranges (CIDR) allowed to reach the Kubernetes API server. Empty: the whole internet."
  type        = list(string)
  default     = []
}

# -----------------------------------------------------------------------------
# Models
# -----------------------------------------------------------------------------
variable "model_deployments" {
  description = <<-EOT
    Foundry model deployments, keyed by deployment name. alias is the name
    callers use; capacity is in thousands of tokens per minute. Without GPT-6
    quota, change model_name and model_version only: the keys and aliases are
    what the gateway and LibreChat know.
  EOT
  type = map(object({
    alias         = string
    model_name    = string
    model_version = string
    model_format  = optional(string, "OpenAI")
    sku_name      = string
    capacity      = number
    enabled       = optional(bool, true)
  }))
  default = {
    gpt-high = {
      alias         = "gpt-high"
      model_name    = "gpt-6-sol"
      model_version = "2026-09-22"
      sku_name      = "GlobalStandard"
      capacity      = 50
    }
    gpt-medium = {
      alias         = "gpt-medium"
      model_name    = "gpt-6.1-terra"
      model_version = "2026-10-26"
      sku_name      = "DataZoneStandard"
      capacity      = 50
    }
    gpt-light = {
      alias         = "gpt-light"
      model_name    = "gpt-6-luna"
      model_version = "2026-09-22"
      sku_name      = "DataZoneStandard"
      capacity      = 50
    }
  }
}

variable "gpu_enabled" {
  description = "Run the self-hosted model on a GPU node (KAITO Workspace, phase 2). The add-on itself is free and always installed."
  type        = bool
  default     = false
}

variable "gpu_instance_type" {
  description = "VM size of the GPU node."
  type        = string
  default     = "Standard_NV36ads_A10_v5"
}

# -----------------------------------------------------------------------------
# Public exposure
# -----------------------------------------------------------------------------
variable "public_exposure" {
  description = <<-EOT
    Publishes LibreChat on <subdomain>.<zone> and Grafana, kagent and the
    registry on *.<subdomain>.<zone>. zone is a Cloudflare zone; the token is
    read from CLOUDFLARE_API_TOKEN (Zone:Read, DNS:Edit). acme_email is the
    Let's Encrypt contact. null: nothing is public.
  EOT
  type = object({
    zone       = string
    subdomain  = optional(string, "events")
    acme_email = string
  })
  default = null

  # An empty subdomain would take over the zone's apex and wildcard records.
  validation {
    condition = var.public_exposure == null || can(regex(
      "^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$", var.public_exposure.subdomain
    ))
    error_message = "public_exposure.subdomain must be a non-empty DNS name, such as events."
  }
}

# -----------------------------------------------------------------------------
# Budget
# -----------------------------------------------------------------------------
variable "budget" {
  description = "Monthly budget of the platform (its resource group and the AKS node resource group) and who is alerted. amount is in the billing currency of the subscription. null: no budget."
  type = object({
    amount         = optional(number, 80)
    contact_emails = list(string)
  })
  default = null

  validation {
    condition     = var.budget == null || try(length(var.budget.contact_emails) > 0, false)
    error_message = "budget.contact_emails needs at least one address."
  }
}

# -----------------------------------------------------------------------------
# Platform (phase 2)
# -----------------------------------------------------------------------------
# Consumed from plan 2 on.
# tflint-ignore: terraform_unused_declarations
variable "deploy_platform" {
  description = <<-EOT
    Two-phase apply. false = infrastructure only (phase 1). true = also install
    the Helm charts (phase 2). The Kubernetes and Helm providers cannot be
    configured from resources that do not exist yet, so the first apply on an
    empty state must run with this false.
  EOT
  type        = bool
  default     = false
}
