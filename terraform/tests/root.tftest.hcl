# Plan only, against mocked providers: no Azure, Entra ID nor Cloudflare access.
# random is the real provider: it works offline, and Terraform cannot mock its
# ephemeral resources.
mock_provider "azurerm" {}
mock_provider "azuread" {}
mock_provider "cloudflare" {}
mock_provider "time" {}

override_data {
  target          = data.azurerm_client_config.current
  override_during = plan
  values = {
    subscription_id = "00000000-0000-0000-0000-000000000000"
    tenant_id       = "00000000-0000-0000-0000-000000000000"
    object_id       = "22222222-2222-2222-2222-222222222222"
  }
}
override_data {
  target          = module.identity.data.azuread_client_config.current
  override_during = plan
  values          = { object_id = "22222222-2222-2222-2222-222222222222" }
}
override_data {
  target          = module.identity.data.azuread_service_principal.msgraph
  override_during = plan
  values          = { object_id = "99999999-0000-0000-0000-000000000003" }
}
override_data {
  target          = data.cloudflare_zone.public
  override_during = plan
  values          = { id = "0123456789abcdef0123456789abcdef" }
}

# The nulls keep a local terraform.tfvars, which terraform test loads too, from
# turning these on.
variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
  public_exposure = null
  budget          = null
}

run "defaults" {
  command = plan

  assert {
    condition     = var.name_prefix == "agtevt" && output.resource_group_name == "rg-agtevt"
    error_message = "The default prefix must be agtevt."
  }
  assert {
    condition     = output.cluster_name == "aks-agtevt" && output.key_vault_name == "kv-agtevt" && output.postgres_server_name != null
    error_message = "The outputs must expose the names of the cluster, the vault and the server."
  }
  # The cluster region had no AKS capacity for new clusters; the models are
  # only deployed in the Foundry region. The two must be set apart.
  assert {
    condition     = output.location == "francecentral" && output.foundry_location == "swedencentral"
    error_message = "By default the platform is in francecentral and Foundry in swedencentral."
  }
  assert {
    condition     = output.tenant_id == "00000000-0000-0000-0000-000000000000"
    error_message = "tenant_id must be the tenant of the identity running Terraform."
  }

  # Nothing public unless asked for.
  assert {
    condition     = length(cloudflare_dns_record.public) == 0 && length(data.cloudflare_zone.public) == 0
    error_message = "No DNS record without public_exposure."
  }
  assert {
    condition     = module.foundation.public_ip_name == null && output.public_ip_address == null
    error_message = "No public IP without public_exposure."
  }
  assert {
    condition     = output.public_hosts == null && output.portal_client_id == null
    error_message = "public_hosts and portal_client_id must be null without public_exposure."
  }
  assert {
    condition     = length(azurerm_role_assignment.aks_public_ip) == 0
    error_message = "The cluster identity needs no role without a public IP."
  }

  assert {
    condition     = length(azurerm_consumption_budget_subscription.platform) == 0 && length(time_static.budget_start) == 0
    error_message = "No budget when budget is null."
  }
  assert {
    condition = output.models == {
      gpt-high   = { deployment = "gpt-high", model_name = "gpt-6-sol", sku_name = "GlobalStandard" }
      gpt-medium = { deployment = "gpt-medium", model_name = "gpt-6.1-terra", sku_name = "DataZoneStandard" }
      gpt-light  = { deployment = "gpt-light", model_name = "gpt-6-luna", sku_name = "DataZoneStandard" }
    }
    error_message = "Unexpected default models."
  }
  assert {
    condition = { for k, m in var.model_deployments : k => "${m.model_version}/${m.capacity}" } == {
      gpt-high   = "2026-09-22/50"
      gpt-medium = "2026-10-26/50"
      gpt-light  = "2026-09-22/50"
    }
    error_message = "Unexpected default model versions or capacities."
  }
}

# What the platform root (terraform/platform) reads from this state.
run "platform_root_inputs" {
  command = plan

  override_resource {
    target          = module.identity.azuread_application.gateway_api
    override_during = plan
    values = {
      id        = "/applications/aaaaaaaa-0000-0000-0000-000000000001"
      client_id = "aaaaaaaa-0000-0000-0000-000000000002"
    }
  }

  assert {
    condition     = output.node_resource_group_name == "rg-agtevt-nodes"
    error_message = "node_resource_group_name must be the node resource group of the cluster."
  }
  assert {
    condition     = output.foundry_account_name == "fdy-agtevt" && output.foundry_project_name == module.ai.foundry_project_name
    error_message = "The outputs must expose the Foundry account and project."
  }
  assert {
    condition     = output.gateway_scope == "api://aaaaaaaa-0000-0000-0000-000000000002/agents.invoke"
    error_message = "gateway_scope must be the agents.invoke scope of the gateway API application."
  }
  assert {
    condition     = output.public_ip_name == null && output.acme_email == null
    error_message = "public_ip_name and acme_email must be null without public_exposure."
  }
}

run "workload_identities" {
  command = plan

  assert {
    condition = { for k, w in local.workload_identities : k => "${w.namespace}/${w.service_account}" } == {
      gateway        = "agentgateway-system/ai-gateway"
      gateway-public = "agentgateway-system/public-gateway"
      kagent         = "kagent/keyvault-reader"
      substrate      = "ate-system/keyvault-reader"
      db-prep        = "kagent/db-prep"
      librechat      = "librechat/keyvault-reader"
      agentregistry  = "agentregistry/keyvault-reader"
      portal         = "portal/oauth2-proxy"
      grafana        = "monitoring/kps-grafana"
    }
    error_message = "Unexpected workload identities."
  }
  assert {
    condition     = toset(keys(output.workload_identities)) == toset(keys(local.workload_identities)) && output.workload_identities["db-prep"].name == "id-agtevt-db-prep"
    error_message = "Every workload identity must be in the output."
  }
}

# The database preparation runs once per database, each in its own namespace.
run "db_prep_is_federated_to_both_namespaces" {
  command = plan

  assert {
    condition = module.identity.federated_subjects["db-prep"] == toset([
      "system:serviceaccount:kagent:db-prep",
      "system:serviceaccount:agentregistry:db-prep",
    ])
    error_message = "db-prep must be federated to kagent/db-prep and agentregistry/db-prep, nothing else."
  }
  assert {
    condition     = alltrue([for k, s in module.identity.federated_subjects : length(s) == 1 if k != "db-prep"])
    error_message = "Only db-prep is trusted from two namespaces."
  }
}

# The GPU belongs to terraform/platform, which switches it on and off. Read from
# the sources: a test cannot name an output that does not exist.
run "phase1_declares_no_gpu_variable" {
  command = plan

  assert {
    condition = alltrue([
      for f in fileset(path.root, "*.tf") :
      length(regexall("(?m)^\\s*(variable|output)\\s+\"gpu_", file("${path.root}/${f}"))) == 0
    ])
    error_message = "Phase 1 must declare no GPU variable nor output."
  }
}

# Distinct principals, so that a role given to the wrong identity shows.
run "roles_and_secret_readers" {
  command = plan

  variables {
    public_exposure = { zone = "example.org", acme_email = "a@example.org" }
  }

  override_module {
    target          = module.identity
    override_during = plan
    outputs = {
      workload_identities = {
        gateway        = { client_id = "c", principal_id = "10000000-0000-0000-0000-000000000001", name = "id-gateway" }
        gateway-public = { client_id = "c", principal_id = "10000000-0000-0000-0000-000000000002", name = "id-gateway-public" }
        kagent         = { client_id = "c", principal_id = "10000000-0000-0000-0000-000000000003", name = "id-kagent" }
        substrate      = { client_id = "c", principal_id = "10000000-0000-0000-0000-000000000004", name = "id-substrate" }
        db-prep        = { client_id = "c", principal_id = "10000000-0000-0000-0000-000000000005", name = "id-db-prep" }
        librechat      = { client_id = "c", principal_id = "10000000-0000-0000-0000-000000000006", name = "id-librechat" }
        agentregistry  = { client_id = "c", principal_id = "10000000-0000-0000-0000-000000000007", name = "id-agentregistry" }
        portal         = { client_id = "c", principal_id = "10000000-0000-0000-0000-000000000008", name = "id-portal" }
        grafana        = { client_id = "c", principal_id = "10000000-0000-0000-0000-000000000009", name = "id-grafana" }
      }
      gateway_api_audience    = "aaaaaaaa-0000-0000-0000-000000000002"
      librechat_client_id     = "bbbbbbbb-0000-0000-0000-000000000002"
      librechat_client_secret = "not-a-real-secret"
      portal_client_id        = "cccccccc-0000-0000-0000-000000000002"
    }
  }
  override_resource {
    target          = module.ai.azurerm_cognitive_account.foundry
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt/providers/Microsoft.CognitiveServices/accounts/fdy-agtevt"
    }
  }
  override_resource {
    target          = module.foundation.azurerm_log_analytics_workspace.this
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt/providers/Microsoft.OperationalInsights/workspaces/log-agtevt"
    }
  }
  override_resource {
    target          = module.foundation.azurerm_resource_group.this
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt"
    }
  }

  override_resource {
    target          = module.foundation.azurerm_kubernetes_cluster.this
    override_during = plan
    values = {
      id       = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-agtevt/providers/Microsoft.ContainerService/managedClusters/aks-agtevt"
      identity = { principal_id = "10000000-0000-0000-0000-00000000000a" }
    }
  }

  assert {
    condition = { for k, r in azurerm_role_assignment.workload : k => "${r.principal_id} ${basename(r.role_definition_id)} ${basename(r.scope)}" } == {
      gateway-foundry = "10000000-0000-0000-0000-000000000001 a97b65f3-24c7-4388-baec-2e87135dc908 fdy-agtevt"
      grafana-logs    = "10000000-0000-0000-0000-000000000009 73c42c96-874c-492b-b04d-ab87d138a893 log-agtevt"
    }
    error_message = "The internal gateway calls Foundry, Grafana reads the logs, and nobody else gets a role here: the public gateway serves no model."
  }
  assert {
    condition = (
      basename(azurerm_role_assignment.aks_public_ip[0].role_definition_id) == "4d97b98b-1d4f-4787-a291-c67834d212e7"
      && endswith(azurerm_role_assignment.aks_public_ip[0].scope, "/resourceGroups/rg-agtevt")
      && azurerm_role_assignment.aks_public_ip[0].principal_id == "10000000-0000-0000-0000-00000000000a"
    )
    error_message = "The cluster identity must be Network Contributor on the resource group, to attach the public IP."
  }

  # Key Vault inventory: who reads what, and nothing more.
  assert {
    condition = { for k, r in local.secret_readers : k => join(" ", sort(r.secrets)) } == {
      kagent        = "pg-kagent-owner pg-kagent-readwrite"
      substrate     = "pg-substrate-owner pg-substrate-readwrite rustfs-access-key rustfs-secret-key"
      agentregistry = "pg-agentregistry"
      db-prep       = "pg-agentregistry pg-kagent-owner pg-kagent-readwrite pg-substrate-owner pg-substrate-readwrite"
      portal        = "oauth2-cookie-grafana oauth2-cookie-kagent oauth2-cookie-registry"
      librechat     = "librechat-creds-iv librechat-creds-key librechat-jwt-refresh-secret librechat-jwt-secret librechat-meili-key librechat-mongodb-root-password librechat-oidc-client-secret librechat-session-secret"
      gateway       = "scaleway-api-key"
    }
    error_message = "Unexpected Key Vault readers."
  }
  assert {
    condition     = alltrue([for k, r in local.secret_readers : r.principal_id == module.identity.workload_identities[k].principal_id])
    error_message = "Each reader must be the workload identity of the same name."
  }
  assert {
    condition = module.secrets.secret_names == toset([
      "pg-kagent-owner", "pg-kagent-readwrite", "pg-substrate-owner", "pg-substrate-readwrite", "pg-agentregistry",
      "rustfs-access-key", "rustfs-secret-key",
      "oauth2-cookie-grafana", "oauth2-cookie-kagent", "oauth2-cookie-registry",
      "librechat-creds-key", "librechat-creds-iv", "librechat-jwt-secret", "librechat-jwt-refresh-secret",
      "librechat-meili-key", "librechat-session-secret", "librechat-oidc-client-secret",
      "librechat-mongodb-root-password",
      "scaleway-api-key",
    ])
    error_message = "Unexpected Key Vault inventory."
  }
  assert {
    condition = (
      local.generated_secrets["librechat-creds-key"] == { hex = true, length = 64 }
      && local.generated_secrets["librechat-creds-iv"] == { hex = true, length = 32 }
      && alltrue([for k, s in local.generated_secrets : s.length == 32 if startswith(k, "oauth2-cookie-")])
    )
    error_message = "LibreChat needs 64 and 32 hex characters, oauth2-proxy a 32-byte cookie secret."
  }
  # {}: generated, 32 characters.
  assert {
    condition = (
      local.generated_secrets["librechat-mongodb-root-password"] == {}
      && [for k, r in local.secret_readers : k if contains(r.secrets, "librechat-mongodb-root-password")] == ["librechat"]
    )
    error_message = "The MongoDB root password must be generated and read by LibreChat only."
  }
}

run "public_exposure" {
  command = plan

  variables {
    public_exposure = { zone = "example.org", acme_email = "a@example.org" }
  }

  override_resource {
    target          = module.foundation.azurerm_public_ip.gateway
    override_during = plan
    values          = { ip_address = "203.0.113.10" }
  }

  assert {
    condition     = toset([for r in cloudflare_dns_record.public : r.name]) == toset(["events.example.org", "*.events.example.org"])
    error_message = "Exactly two records: events.example.org and *.events.example.org."
  }
  assert {
    condition = alltrue([
      for r in cloudflare_dns_record.public :
      r.type == "A" && r.proxied == false && r.ttl == 300 && r.content == "203.0.113.10" && r.zone_id == "0123456789abcdef0123456789abcdef"
    ])
    error_message = "The records must be unproxied A records to the public IP, TTL 300."
  }
  assert {
    condition = output.public_hosts == {
      chat     = "events.example.org"
      grafana  = "grafana.events.example.org"
      kagent   = "kagent.events.example.org"
      registry = "registry.events.example.org"
    }
    error_message = "Unexpected public host names."
  }
  assert {
    condition     = output.public_ip_name == module.foundation.public_ip_name && output.public_ip_name != null && output.acme_email == "a@example.org"
    error_message = "public_ip_name and acme_email must be set with public_exposure."
  }
  assert {
    condition     = output.public_ip_address == "203.0.113.10" && length(azurerm_role_assignment.aks_public_ip) == 1
    error_message = "The public IP must exist and the cluster identity must be able to attach it."
  }
}

run "empty_subdomain_rejected" {
  command = plan

  variables {
    public_exposure = { zone = "example.org", subdomain = "", acme_email = "a@example.org" }
  }

  expect_failures = [var.public_exposure]
}

run "budget" {
  command = plan

  variables {
    budget = { contact_emails = ["a@example.org"] }
  }

  override_resource {
    target          = time_static.budget_start
    override_during = plan
    values          = { rfc3339 = "2027-01-17T09:30:00Z" }
  }

  assert {
    condition = (
      azurerm_consumption_budget_subscription.platform[0].amount == 80
      && azurerm_consumption_budget_subscription.platform[0].time_grain == "Monthly"
    )
    error_message = "The default budget is 80 a month."
  }
  # The nodes, their disks and the load balancer are billed in the second group.
  assert {
    condition = (
      azurerm_consumption_budget_subscription.platform[0].subscription_id == "/subscriptions/00000000-0000-0000-0000-000000000000"
      && one([
        for d in one(azurerm_consumption_budget_subscription.platform[0].filter).dimension : join(" ", sort(d.values)) if d.name == "ResourceGroupName"
      ]) == "rg-agtevt rg-agtevt-nodes"
    )
    error_message = "The budget must cover the platform's resource group and the node resource group, and nothing else."
  }
  assert {
    condition     = strcontains(file("${path.root}/modules/foundation/main.tf"), "node_resource_group = \"rg-$${var.base}-nodes\"")
    error_message = "local.node_resource_group_name no longer matches the node resource group of modules/foundation."
  }
  assert {
    condition     = azurerm_consumption_budget_subscription.platform[0].time_period[0].start_date == "2027-01-01T00:00:00Z"
    error_message = "The budget must start on the first day of the month it is created in."
  }
  assert {
    condition = toset([
      for n in azurerm_consumption_budget_subscription.platform[0].notification : "${n.threshold} ${n.threshold_type}"
    ]) == toset(["50 Actual", "80 Actual", "100 Forecasted"])
    error_message = "Alerts at 50 and 80 % of the actual cost, 100 % of the forecast."
  }
  assert {
    condition = alltrue([
      for n in azurerm_consumption_budget_subscription.platform[0].notification : n.contact_emails == tolist(["a@example.org"])
    ])
    error_message = "Every alert must go to contact_emails."
  }
}

run "budget_without_contact_rejected" {
  command = plan

  variables {
    budget = { contact_emails = [] }
  }

  expect_failures = [var.budget]
}

# Allowed (the Geneva platform's prefix), but never the default: see "defaults".
run "other_prefix_accepted" {
  command = plan

  variables {
    name_prefix = "agwpoc"
  }

  assert {
    condition     = output.resource_group_name == "rg-agwpoc"
    error_message = "Every name must follow name_prefix."
  }
}
