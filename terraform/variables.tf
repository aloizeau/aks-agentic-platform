# -----------------------------------------------------------------------------
# Core
# -----------------------------------------------------------------------------
variable "subscription_id" {
  description = "Azure subscription ID the platform is deployed into."
  type        = string
}

variable "name_prefix" {
  description = "Short prefix for all resource names. Lowercase alphanumeric, 3-10 chars."
  type        = string
  default     = "agtevt"

  validation {
    condition     = can(regex("^[a-z0-9]{3,10}$", var.name_prefix))
    error_message = "name_prefix must be 3-10 lowercase alphanumeric characters."
  }
}

# tflint-ignore: terraform_unused_declarations
variable "location" {
  description = "Azure region for all resources."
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
# Platform (phase 2)
# -----------------------------------------------------------------------------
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
