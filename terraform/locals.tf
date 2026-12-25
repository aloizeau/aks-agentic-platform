locals {
  base = var.name_prefix
  tags = var.tags

  # Not an output of modules/foundation: must stay equal to node_resource_group
  # of azurerm_kubernetes_cluster.this in modules/foundation/main.tf.
  node_resource_group_name = "rg-${local.base}-nodes"

  # Unique in the subscription.
  budget_name = "budget-${local.base}"

  # Public host names (var.public_exposure). null: nothing public.
  public_base = var.public_exposure == null ? null : "${var.public_exposure.subdomain}.${var.public_exposure.zone}"
  public_hosts = var.public_exposure == null ? null : {
    chat     = local.public_base
    grafana  = "grafana.${local.public_base}"
    kagent   = "kagent.${local.public_base}"
    registry = "registry.${local.public_base}"
  }

  # Workloads that need an Azure identity, and the namespace and service account
  # they run under. One identity per gateway: internal and public.
  workload_identities = {
    gateway        = { namespace = "agentgateway-system", service_account = "ai-gateway" }
    gateway-public = { namespace = "agentgateway-system", service_account = "public-gateway" }
    kagent         = { namespace = "kagent", service_account = "keyvault-reader" }
    substrate      = { namespace = "ate-system", service_account = "keyvault-reader" }
    db-prep        = { namespace = "kagent", service_account = "db-prep" }
    librechat      = { namespace = "librechat", service_account = "keyvault-reader" }
    agentregistry  = { namespace = "agentregistry", service_account = "keyvault-reader" }
    portal         = { namespace = "portal", service_account = "oauth2-proxy" }
    grafana        = { namespace = "monitoring", service_account = "kps-grafana" }
  }

  # An identity used from a second namespace: the database preparation also
  # creates the role of agentregistry, in its namespace.
  additional_federations = {
    db-prep-agentregistry = { identity = "db-prep", namespace = "agentregistry", service_account = "db-prep" }
  }

  # Key Vault inventory. {}: 32 alphanumeric characters.
  generated_secrets = {
    pg-kagent-owner        = {}
    pg-kagent-readwrite    = {}
    pg-substrate-owner     = {}
    pg-substrate-readwrite = {}
    pg-agentregistry       = {}

    rustfs-access-key = {}
    rustfs-secret-key = {}

    # oauth2-proxy takes a cookie secret of 16, 24 or 32 bytes.
    oauth2-cookie-grafana  = { length = 32 }
    oauth2-cookie-kagent   = { length = 32 }
    oauth2-cookie-registry = { length = 32 }

    # AES-256 key and its 16-byte IV, in hexadecimal as LibreChat expects them.
    librechat-creds-key          = { length = 64, hex = true }
    librechat-creds-iv           = { length = 32, hex = true }
    librechat-jwt-secret         = {}
    librechat-jwt-refresh-secret = {}
    librechat-meili-key          = {}
    librechat-session-secret     = {}

    librechat-mongodb-root-password = {}
  }

  # Workload identity => the secrets it reads.
  secret_readers = {
    for workload, secrets in {
      kagent        = ["pg-kagent-owner", "pg-kagent-readwrite"]
      substrate     = ["pg-substrate-owner", "pg-substrate-readwrite", "rustfs-access-key", "rustfs-secret-key"]
      agentregistry = ["pg-agentregistry"]
      # Creates the PostgreSQL roles, hence every database password.
      db-prep = [
        "pg-kagent-owner", "pg-kagent-readwrite",
        "pg-substrate-owner", "pg-substrate-readwrite",
        "pg-agentregistry",
      ]
      portal = ["oauth2-cookie-grafana", "oauth2-cookie-kagent", "oauth2-cookie-registry"]
      librechat = [
        "librechat-creds-key", "librechat-creds-iv",
        "librechat-jwt-secret", "librechat-jwt-refresh-secret",
        "librechat-meili-key", "librechat-session-secret",
        "librechat-oidc-client-secret", "librechat-mongodb-root-password",
      ]
      gateway = ["scaleway-api-key"]
      } : workload => {
      principal_id = module.identity.workload_identities[workload].principal_id
      secrets      = secrets
    }
  }

  # Built-in role definition GUIDs. We assign by GUID, not by name: Microsoft
  # renamed the Foundry roles (Azure AI User -> Foundry User) keeping the same
  # IDs, and explicitly recommends using the GUID while the rename rolls out.
  role_ids = {
    # Cognitive Services User. Required rather than "Cognitive Services OpenAI
    # User" because the latter only grants access to OpenAI models and returns
    # 401 on Mistral, DeepSeek and other model families served by the same
    # Foundry account.
    cognitive_services_user   = "a97b65f3-24c7-4388-baec-2e87135dc908"
    log_analytics_reader      = "73c42c96-874c-492b-b04d-ab87d138a893"
    network_contributor       = "4d97b98b-1d4f-4787-a291-c67834d212e7"
    key_vault_secrets_user    = "4633458b-17de-408a-b874-0445c86b69e6"
    key_vault_secrets_officer = "b86a8fe4-44ce-4948-aee5-eccb2c155cd7"
  }

  role_definition_prefix = "/subscriptions/${var.subscription_id}/providers/Microsoft.Authorization/roleDefinitions"
}
