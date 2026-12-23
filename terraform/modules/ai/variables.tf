variable "base" {
  description = "Name prefix of every resource (fdy-<base>, proj-<base>)."
  type        = string
}

variable "location" {
  description = "Azure region of every resource."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group of the Foundry account."
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
}

variable "log_analytics_id" {
  description = "Log Analytics workspace receiving the account's audit logs and metrics."
  type        = string
}

variable "model_deployments" {
  description = "Model deployments of the Foundry account, keyed by deployment name. alias is the name callers use; capacity is in thousands of tokens per minute."
  type = map(object({
    alias         = string
    model_name    = string
    model_version = string
    model_format  = optional(string, "OpenAI")
    sku_name      = string
    capacity      = number
    enabled       = optional(bool, true)
  }))

  validation {
    condition     = length(distinct([for v in var.model_deployments : v.alias])) == length(var.model_deployments)
    error_message = "Each model deployment must have its own alias."
  }
}
