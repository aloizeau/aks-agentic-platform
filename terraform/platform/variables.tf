# -----------------------------------------------------------------------------
# Subscription and state
# -----------------------------------------------------------------------------
variable "subscription_id" {
  description = "Azure subscription ID the platform is deployed into."
  type        = string
}

# The three state_* values are written to state.auto.tfvars by
# scripts/bootstrap-state.ps1.
variable "state_resource_group" {
  description = "Resource group of the storage account that holds the phase 1 state."
  type        = string
}

variable "state_storage_account" {
  description = "Storage account that holds the phase 1 state."
  type        = string
}

variable "state_container" {
  description = "Blob container that holds the phase 1 state."
  type        = string
}

# -----------------------------------------------------------------------------
# Models
# -----------------------------------------------------------------------------
variable "model_label_format" {
  description = "Format of the model names users pick: the first %s is the alias, the second where the model runs. The default gives plain identifiers, without spaces or parentheses: set it only for another pattern."
  type        = string
  default     = "%s-%s"
  nullable    = false

  validation {
    condition     = length(regexall("%s", var.model_label_format)) == 2 && length(regexall("%", var.model_label_format)) == 2
    error_message = "model_label_format must contain %s exactly twice and no other % sign."
  }

  # "*" is a wildcard for the gateway, and the chart refuses the others.
  validation {
    condition     = !can(regex("[*\"\\\\[:cntrl:]]", var.model_label_format))
    error_message = "model_label_format must not contain *, a double quote, a backslash or a control character."
  }
}

variable "local_model" {
  description = "Self-hosted OpenAI-compatible model published by the gateway: name callers use, base URL and the model name the server expects. null: none."
  type = object({
    name         = string
    base_url     = string
    served_model = string
  })
  default = null

  validation {
    condition = var.local_model == null ? true : (
      try(length(var.local_model.name) > 0 && length(var.local_model.served_model) > 0, false) &&
      can(regex("^https?://[^/]+", var.local_model.base_url))
    )
    error_message = "local_model needs a non-empty name and served_model, and an http(s) base_url."
  }

  # The name ends up in the published model name, a plain identifier.
  validation {
    condition     = var.local_model == null ? true : !can(regex("[[:space:][:cntrl:]()*\"\\\\]", var.local_model.name))
    error_message = "local_model.name must not contain spaces, parentheses, *, a double quote, a backslash or a control character."
  }
}

variable "scaleway_model" {
  description = "Scaleway model published by the gateway: name callers use, base URL and the model name Scaleway expects. null: none."
  type = object({
    name         = string
    base_url     = string
    served_model = string
  })
  default = null

  validation {
    condition = var.scaleway_model == null ? true : (
      try(length(var.scaleway_model.name) > 0 && length(var.scaleway_model.served_model) > 0, false) &&
      can(regex("^https?://[^/]+", var.scaleway_model.base_url))
    )
    error_message = "scaleway_model needs a non-empty name and served_model, and an http(s) base_url."
  }

  # The name ends up in the published model name, a plain identifier.
  validation {
    condition     = var.scaleway_model == null ? true : !can(regex("[[:space:][:cntrl:]()*\"\\\\]", var.scaleway_model.name))
    error_message = "scaleway_model.name must not contain spaces, parentheses, *, a double quote, a backslash or a control character."
  }
}

# -----------------------------------------------------------------------------
# Limits and metrics
# -----------------------------------------------------------------------------
variable "token_limit_per_user_per_hour" {
  description = "Tokens each user may consume per hour through the gateway."
  type        = number
  default     = 200000
  nullable    = false

  validation {
    condition     = var.token_limit_per_user_per_hour > 0 && floor(var.token_limit_per_user_per_hour) == var.token_limit_per_user_per_hour
    error_message = "token_limit_per_user_per_hour must be a positive integer."
  }
}

variable "request_limit_per_user_per_minute" {
  description = "Requests each user may send per minute through the gateway."
  type        = number
  default     = 60
  nullable    = false

  validation {
    condition     = var.request_limit_per_user_per_minute > 0 && floor(var.request_limit_per_user_per_minute) == var.request_limit_per_user_per_minute
    error_message = "request_limit_per_user_per_minute must be a positive integer."
  }
}

variable "metrics_user_label" {
  description = "Label the gateway metrics with the user, one time series per user."
  type        = bool
  default     = true
  nullable    = false
}

variable "model_prices" {
  description = "Price of the models in the gateway cost metrics, by deployment name: USD per million tokens, as decimal strings. The gateway looks up the model name returned by Azure first: to override a model its built-in catalog already prices, add that name too. Empty: built-in catalog only."
  type = map(object({
    input  = string
    output = string
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue(flatten([
      for price in values(var.model_prices) : [
        for usd in [price.input, price.output] : can(regex("^[0-9]+(\\.[0-9]+)?$", usd))
      ]
    ]))
    error_message = "model_prices needs decimal strings, for example { input = \"2.00\", output = \"12.00\" }."
  }
}

# -----------------------------------------------------------------------------
# kagent and agents
# -----------------------------------------------------------------------------
variable "kagent_enabled" {
  description = "Install kagent, Agent Substrate and the agents. false: the platform is the gateway and LibreChat only."
  type        = bool
  default     = true
  nullable    = false
}

variable "agents" {
  description = "Agents published with kagent, by name (a DNS label of at most 40 characters): what each one does, its system prompt, the model alias it calls and its tools. 1 to 16 agents when kagent_enabled is true."
  type = map(object({
    description   = string
    system_prompt = string
    model_alias   = optional(string, "gpt-medium")
    tools         = optional(list(string), [])
  }))
  default = {
    platform-guide = {
      description   = "Explique la plateforme et la façon de s'en servir."
      system_prompt = "Tu es le guide de la plateforme. Réponds en français, brièvement et clairement. Si tu ne sais pas, dis-le."
    }
    cluster-observer = {
      description   = "Décrit l'état du cluster, sans rien modifier."
      system_prompt = "Tu observes le cluster. Réponds en français, brièvement. Tu ne modifies rien."
    }
  }
  nullable = false

  validation {
    condition     = alltrue([for name in keys(var.agents) : can(regex("^[a-z0-9]([-a-z0-9]{0,38}[a-z0-9])?$", name))])
    error_message = "Each agent name must be a DNS label of at most 40 characters: lowercase letters, digits and hyphens."
  }

  validation {
    condition     = var.kagent_enabled ? length(var.agents) >= 1 && length(var.agents) <= 16 : true
    error_message = "agents needs 1 to 16 entries when kagent_enabled is true."
  }
}

# tflint-ignore: terraform_unused_declarations
variable "agent_token_limit_per_hour" {
  description = "Tokens each agent may consume per hour through the gateway."
  type        = number
  default     = 200000
  nullable    = false

  validation {
    condition = (
      var.agent_token_limit_per_hour >= 1 && var.agent_token_limit_per_hour <= 2147483647 &&
      floor(var.agent_token_limit_per_hour) == var.agent_token_limit_per_hour
    )
    error_message = "agent_token_limit_per_hour must be an integer from 1 to 2147483647."
  }
}

# tflint-ignore: terraform_unused_declarations
variable "mcp_request_limit_per_user_per_minute" {
  description = "Requests each user may send per minute to the kagent MCP endpoint."
  type        = number
  default     = 30
  nullable    = false

  validation {
    condition = (
      var.mcp_request_limit_per_user_per_minute >= 1 && var.mcp_request_limit_per_user_per_minute <= 2147483647 &&
      floor(var.mcp_request_limit_per_user_per_minute) == var.mcp_request_limit_per_user_per_minute
    )
    error_message = "mcp_request_limit_per_user_per_minute must be an integer from 1 to 2147483647."
  }
}
