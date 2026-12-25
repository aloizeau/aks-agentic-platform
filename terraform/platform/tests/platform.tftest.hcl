# Plan only, against mocked providers and a fake phase 1 state: no Azure nor
# cluster access.
mock_provider "azurerm" {}
mock_provider "helm" {}
mock_provider "kubernetes" {}

# Every value the platform reads from phase 1: extend it here.
override_data {
  target          = data.terraform_remote_state.azure
  override_during = plan
  values = {
    outputs = {
      tenant_id                = "00000000-0000-0000-0000-000000000000"
      resource_group_name      = "rg-agtevt"
      cluster_name             = "aks-agtevt"
      node_resource_group_name = "rg-agtevt-nodes"
      location                 = "francecentral"
      key_vault_name           = "kv-agtevt"
      key_vault_uri            = "https://kv-agtevt.vault.azure.net/"
      postgres_fqdn            = "pg-agtevt.postgres.database.azure.com"
      public_ip_address        = null
      public_ip_name           = null
      public_hosts             = null
      acme_email               = null
      models = {
        gpt-high   = { deployment = "gpt-high", model_name = "gpt-6-sol", sku_name = "GlobalStandard" }
        gpt-medium = { deployment = "gpt-medium", model_name = "gpt-6.1-terra", sku_name = "DataZoneStandard" }
        gpt-light  = { deployment = "gpt-light", model_name = "gpt-6-luna", sku_name = "DataZoneStandard" }
      }
      foundry_account_name = "aif-agtevt"
      foundry_project_name = "proj-agtevt"
      workload_identities = {
        gateway        = { client_id = "11111111-0000-0000-0000-000000000001", principal_id = "11111111-0000-0000-0000-000000000101", name = "id-agtevt-gateway", namespace = "agentgateway-system", service_account = "ai-gateway" }
        gateway-public = { client_id = "11111111-0000-0000-0000-000000000002", principal_id = "11111111-0000-0000-0000-000000000102", name = "id-agtevt-gateway-public", namespace = "agentgateway-system", service_account = "public-gateway" }
        librechat      = { client_id = "11111111-0000-0000-0000-000000000003", principal_id = "11111111-0000-0000-0000-000000000103", name = "id-agtevt-librechat", namespace = "librechat", service_account = "keyvault-reader" }
        kagent         = { client_id = "11111111-0000-0000-0000-000000000004", principal_id = "11111111-0000-0000-0000-000000000104", name = "id-agtevt-kagent", namespace = "kagent", service_account = "keyvault-reader" }
        substrate      = { client_id = "11111111-0000-0000-0000-000000000005", principal_id = "11111111-0000-0000-0000-000000000105", name = "id-agtevt-substrate", namespace = "ate-system", service_account = "keyvault-reader" }
        db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", principal_id = "11111111-0000-0000-0000-000000000106", name = "id-agtevt-db-prep", namespace = "kagent", service_account = "db-prep" }
        agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008", principal_id = "11111111-0000-0000-0000-000000000108", name = "id-agtevt-agentregistry", namespace = "agentregistry", service_account = "keyvault-reader" }
        portal         = { client_id = "11111111-0000-0000-0000-000000000007", principal_id = "11111111-0000-0000-0000-000000000107", name = "id-agtevt-portal", namespace = "portal", service_account = "oauth2-proxy" }
      }
      gateway_api_audience = "33333333-0000-0000-0000-000000000001"
      gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
      librechat_client_id  = "33333333-0000-0000-0000-000000000002"
      portal_client_id     = null
    }
  }
}

override_data {
  target          = data.azurerm_kubernetes_cluster.this
  override_during = plan
  values = {
    oidc_issuer_url = "https://francecentral.oic.prod-aks.azure.com/tenant/cluster/"
    network_profile = [{ pod_cidr = "10.244.0.0/16" }]
    kube_admin_config = [{
      host                   = "https://aks-agtevt.example.invalid:443"
      client_certificate     = "Y2VydA=="
      client_key             = "a2V5"
      cluster_ca_certificate = "Y2E="
      username               = "clusterAdmin"
      password               = ""
    }]
  }
}

# Every variable is pinned so that a local terraform.tfvars, which terraform
# test loads too, cannot change what is tested. A null gives the declared default.
variables {
  subscription_id       = "00000000-0000-0000-0000-000000000000"
  state_resource_group  = "rg-agtevt-tfstate"
  state_storage_account = "stagtevttf00000000"
  state_container       = "tfstate"

  model_label_format                = null
  token_limit_per_user_per_hour     = null
  request_limit_per_user_per_minute = null
  metrics_user_label                = null
  model_prices                      = null
  local_model                       = null
  scaleway_model                    = null

  # null means no local model here, not the default: the run
  # kaito_model_default compares this with the declaration.
  gpu_enabled       = null
  gpu_instance_type = null
  kaito_model       = { name = "Phi-4-mini", preset = "phi-4-mini-instruct", served_model = "phi-4-mini-instruct" }

  kagent_enabled                        = null
  agents                                = null
  agent_token_limit_per_hour            = null
  mcp_request_limit_per_user_per_minute = null

  monitoring_enabled        = null
  prometheus_retention_days = null
  prometheus_storage_gb     = null

  registry_enabled = null
}

run "defaults" {
  command = plan

  assert {
    condition     = output.gateway_base_url == "http://ai-gateway.agentgateway-system.svc.cluster.local/v1"
    error_message = "gateway_base_url must be the /v1 URL of the internal gateway Service."
  }
  assert {
    condition     = data.azurerm_kubernetes_cluster.this.name == "aks-agtevt" && data.azurerm_kubernetes_cluster.this.resource_group_name == "rg-agtevt"
    error_message = "The cluster read must be the one phase 1 created."
  }
  assert {
    condition = (
      data.terraform_remote_state.azure.config.key == "agentic-platform.tfstate" &&
      data.terraform_remote_state.azure.config.use_azuread_auth == true &&
      data.terraform_remote_state.azure.config.storage_account_name == "stagtevttf00000000"
    )
    error_message = "Phase 1 outputs must come from its state blob, read with Entra ID."
  }
  assert {
    condition = (
      var.model_label_format == "%s-%s" &&
      var.token_limit_per_user_per_hour == 200000 &&
      var.request_limit_per_user_per_minute == 60 &&
      var.metrics_user_label == true
    )
    error_message = "The functional variables must keep their documented defaults."
  }
}

run "custom_label_format_and_extra_models" {
  command = plan

  variables {
    model_label_format = "%s (%s)"
    kaito_model        = null
    local_model        = { name = "qwen-local", base_url = "http://workspace.kaito.svc.cluster.local/v1", served_model = "qwen" }
    scaleway_model     = { name = "mistral", base_url = "https://api.scaleway.ai/v1", served_model = "mistral" }
  }

  assert {
    condition = jsonencode(output.published_models) == jsonencode([
      "gpt-high (foundry)", "gpt-medium (foundry)", "gpt-light (foundry)", "qwen-local (local-gpu)", "mistral (scaleway)",
    ])
    error_message = "Another format must shape every published name."
  }
}

run "label_format_refuses_a_wildcard" {
  command = plan

  variables {
    model_label_format = "%s-%s*"
  }

  expect_failures = [var.model_label_format]
}

run "label_format_refuses_a_double_quote" {
  command = plan

  variables {
    model_label_format = "%s \"%s\""
  }

  expect_failures = [var.model_label_format]
}

run "label_format_refuses_a_backslash" {
  command = plan

  variables {
    model_label_format = "%s\\%s"
  }

  expect_failures = [var.model_label_format]
}

run "label_format_refuses_a_control_character" {
  command = plan

  variables {
    model_label_format = "%s\t%s"
  }

  expect_failures = [var.model_label_format]
}

run "extra_model_names_are_plain_identifiers" {
  command = plan

  variables {
    kaito_model    = null
    local_model    = { name = "Qwen 3.5", base_url = "http://workspace.kaito.svc.cluster.local/v1", served_model = "qwen" }
    scaleway_model = { name = "mistral(eu)", base_url = "https://api.scaleway.ai/v1", served_model = "mistral" }
  }

  expect_failures = [var.local_model, var.scaleway_model]
}

run "label_format_needs_two_placeholders" {
  command = plan

  variables {
    model_label_format = "%s"
  }

  expect_failures = [var.model_label_format]
}

run "label_format_takes_no_other_verb" {
  command = plan

  variables {
    model_label_format = "%s %s %d"
  }

  expect_failures = [var.model_label_format]
}

run "limits_must_be_positive" {
  command = plan

  variables {
    token_limit_per_user_per_hour     = 0
    request_limit_per_user_per_minute = 1.5
  }

  expect_failures = [var.token_limit_per_user_per_hour, var.request_limit_per_user_per_minute]
}

run "extra_models_must_be_complete" {
  command = plan

  variables {
    kaito_model    = null
    local_model    = { name = "qwen-local", base_url = "workspace.kaito:80", served_model = "qwen" }
    scaleway_model = { name = "", base_url = "https://api.scaleway.ai/v1", served_model = "mistral" }
  }

  expect_failures = [var.local_model, var.scaleway_model]
}

run "base_releases" {
  command = plan

  # The local chart: no repository, its version is the Gateway API one.
  assert {
    condition = (
      helm_release.gateway_api_crds.name == "gateway-api-crds" &&
      helm_release.gateway_api_crds.namespace == "kube-system" &&
      helm_release.gateway_api_crds.repository == null &&
      endswith(helm_release.gateway_api_crds.chart, "/charts/gateway-api-crds") &&
      helm_release.gateway_api_crds.version == "1.7.0" &&
      yamldecode(file("${helm_release.gateway_api_crds.chart}/Chart.yaml")).version == "1.7.0"
    )
    error_message = "gateway-api-crds must install the local Gateway API 1.7.0 chart in kube-system."
  }
  assert {
    condition = (
      helm_release.cert_manager.name == "cert-manager" &&
      helm_release.cert_manager.namespace == "cert-manager" &&
      helm_release.cert_manager.repository == "oci://quay.io/jetstack/charts" &&
      helm_release.cert_manager.chart == "cert-manager" &&
      helm_release.cert_manager.version == "v1.22.0"
    )
    error_message = "cert-manager must be v1.22.0 from quay.io/jetstack, in its own namespace."
  }
  assert {
    condition = (
      yamldecode(helm_release.cert_manager.values[0]).crds.enabled == true &&
      yamldecode(helm_release.cert_manager.values[0]).config.gatewayAPI.enabled == true
    )
    error_message = "cert-manager must install its CRDs and watch the Gateway API."
  }
  assert {
    condition = (
      helm_release.external_secrets.name == "external-secrets" &&
      helm_release.external_secrets.namespace == "external-secrets" &&
      helm_release.external_secrets.repository == "oci://ghcr.io/external-secrets/charts" &&
      helm_release.external_secrets.chart == "external-secrets" &&
      helm_release.external_secrets.version == "3.0.0"
    )
    error_message = "External Secrets Operator must be 3.0.0 from ghcr.io, in its own namespace."
  }
  assert {
    condition = (
      helm_release.agentgateway_crds.name == "agentgateway-crds" &&
      helm_release.agentgateway_crds.namespace == "agentgateway-system" &&
      helm_release.agentgateway_crds.repository == "oci://ghcr.io/agentgateway/charts" &&
      helm_release.agentgateway_crds.chart == "agentgateway-crds" &&
      helm_release.agentgateway_crds.version == "v1.8.1"
    )
    error_message = "The agentgateway CRDs must be v1.8.1, in agentgateway-system."
  }
  assert {
    condition = (
      helm_release.agentgateway.name == "agentgateway" &&
      helm_release.agentgateway.namespace == "agentgateway-system" &&
      helm_release.agentgateway.repository == "oci://ghcr.io/agentgateway/charts" &&
      helm_release.agentgateway.chart == "agentgateway" &&
      helm_release.agentgateway.version == "v1.8.1"
    )
    error_message = "The agentgateway controller must be v1.8.1, in agentgateway-system."
  }
  assert {
    condition     = jsonencode(yamldecode(helm_release.agentgateway.values[0])) == jsonencode({ monitoring = { enabled = true } })
    error_message = "agentgateway must publish its monitors: the kps release brings their CRDs."
  }
  assert {
    condition = alltrue([
      for r in [
        helm_release.gateway_api_crds,
        helm_release.cert_manager,
        helm_release.external_secrets,
        helm_release.agentgateway_crds,
        helm_release.agentgateway,
      ] : try(length(r.version) > 0, false) && r.wait == true && r.atomic == true && r.create_namespace == true
    ])
    error_message = "Every release pins its version, waits, rolls back on failure and creates its namespace."
  }
}

run "gateway_release" {
  command = plan

  variables {
    token_limit_per_user_per_hour     = 5000000
    request_limit_per_user_per_minute = 30
    metrics_user_label                = false
    model_prices                      = { gpt-high = { input = "5.00", output = "30.00" } }
  }

  assert {
    condition = (
      helm_release.gateway.name == "gateway" &&
      helm_release.gateway.namespace == "agentgateway-system" &&
      helm_release.gateway.repository == null &&
      endswith(helm_release.gateway.chart, "/charts/gateway") &&
      helm_release.gateway.version == yamldecode(file("${helm_release.gateway.chart}/Chart.yaml")).version &&
      helm_release.gateway.wait == true &&
      helm_release.gateway.atomic == true
    )
    error_message = "gateway must install the local chart, at its version, in agentgateway-system."
  }
  assert {
    condition = (
      yamldecode(helm_release.gateway.values[0]).tenantId == "00000000-0000-0000-0000-000000000000" &&
      yamldecode(helm_release.gateway.values[0]).gatewayApiAudience == "33333333-0000-0000-0000-000000000001" &&
      yamldecode(helm_release.gateway.values[0]).gatewayClientId == "11111111-0000-0000-0000-000000000001"
    )
    error_message = "The chart must get the tenant, the API audience and the gateway identity of phase 1."
  }
  assert {
    condition = (
      yamldecode(helm_release.gateway.values[0]).limits.tokensPerUserPerHour == 5000000 &&
      yamldecode(helm_release.gateway.values[0]).limits.requestsPerUserPerMinute == 30 &&
      yamldecode(helm_release.gateway.values[0]).metricsUserLabel == false &&
      yamldecode(helm_release.gateway.values[0]).modelCosts.azure.gpt-high.input == "5.00" &&
      yamldecode(helm_release.gateway.values[0]).modelCosts.azure.gpt-high.output == "30.00"
    )
    error_message = "The chart must get the limits, the metrics switch and the prices of the variables."
  }
}

run "gateway_defaults" {
  command = plan

  assert {
    condition = (
      yamldecode(helm_release.gateway.values[0]).limits.tokensPerUserPerHour == 200000 &&
      yamldecode(helm_release.gateway.values[0]).limits.requestsPerUserPerMinute == 60 &&
      yamldecode(helm_release.gateway.values[0]).metricsUserLabel == true &&
      length(yamldecode(helm_release.gateway.values[0]).modelCosts) == 0
    )
    error_message = "By default the chart gets the documented limits and no price."
  }
}

run "model_prices_are_decimal_strings" {
  command = plan

  variables {
    model_prices = { gpt-high = { input = "5,00", output = "30.00" } }
  }

  expect_failures = [var.model_prices]
}

run "prices_accept_a_provider" {
  command = plan

  variables {
    model_prices = {
      "gpt-6.1-terra" = { input = "1.10", output = "5.50" }
      gpt-6-sol       = { input = "2.20", output = "11.00", cache_read = "0.22", cache_write = "2.75", provider = "azure" }
      mistral-small   = { input = "0.15", output = "0.35", cache_read = "0.05", provider = "openai" }
    }
  }

  # The whole map: without a provider it is Azure, and a rate left out is absent.
  assert {
    condition = jsonencode(yamldecode(helm_release.gateway.values[0]).modelCosts) == jsonencode({
      azure = {
        "gpt-6.1-terra" = { input = "1.10", output = "5.50" }
        gpt-6-sol       = { input = "2.20", output = "11.00", cacheRead = "0.22", cacheWrite = "2.75" }
      }
      openai = {
        mistral-small = { input = "0.15", output = "0.35", cacheRead = "0.05" }
      }
    })
    error_message = "The chart must get the prices by provider, azure by default, without the rates left out."
  }
}

run "prices_refuse_an_unknown_provider" {
  command = plan

  variables {
    model_prices = { mistral-small = { input = "0.15", output = "0.35", provider = "mistral" } }
  }

  expect_failures = [var.model_prices]
}

run "cache_prices_are_decimal_strings" {
  command = plan

  variables {
    model_prices = { gpt-6-sol = { input = "2.00", output = "10.00", cache_read = "" } }
  }

  expect_failures = [var.model_prices]
}

run "metrics_know_every_published_model" {
  command = plan

  variables {
    kaito_model    = null
    local_model    = { name = "Qwen3.5", base_url = "http://workspace.kaito.svc.cluster.local/v1", served_model = "qwen" }
    scaleway_model = { name = "mistral", base_url = "https://api.scaleway.ai/v1", served_model = "mistral-small" }
  }

  assert {
    condition = jsonencode(yamldecode(helm_release.gateway.values[0]).metrics) == jsonencode({
      models = [
        { name = "gpt-high-foundry", family = "foundry" },
        { name = "gpt-medium-foundry", family = "foundry" },
        { name = "gpt-light-foundry", family = "foundry" },
        { name = "Qwen3.5-local-gpu", family = "local-gpu" },
        { name = "mistral-scaleway", family = "scaleway" },
      ]
    })
    error_message = "The metrics must know every published model and where it runs."
  }
  assert {
    condition     = jsonencode([for m in yamldecode(helm_release.gateway.values[0]).metrics.models : m.name]) == jsonencode(output.published_models)
    error_message = "The metrics must label the names published to the callers."
  }
}

run "metrics_have_no_model_label_without_monitoring" {
  command = plan

  variables {
    monitoring_enabled = false
  }

  assert {
    condition     = length(yamldecode(helm_release.gateway.values[0]).metrics.models) == 0
    error_message = "With monitoring_enabled = false the gateway chart must render what it did before."
  }
}

run "nothing_public_without_hosts" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.gateway.values[0]).public.enabled == false
    error_message = "Without public_hosts the chart must render nothing public."
  }
  assert {
    condition     = length(kubernetes_labels.public_gateway_namespace) == 0
    error_message = "Without public_hosts no namespace is opened to the public Gateway."
  }
}

# A state file does not keep a null output: the attributes are then missing.
run "nothing_public_when_the_state_has_no_public_outputs" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.gateway.values[0]).public.enabled == false &&
      yamldecode(helm_release.gateway.values[0]).public.chatHost == "" &&
      yamldecode(helm_release.gateway.values[0]).public.publicIpName == "" &&
      yamldecode(helm_release.gateway.values[0]).public.acmeEmail == ""
    )
    error_message = "Missing public outputs must give empty strings, which the chart accepts when disabled."
  }
  assert {
    condition     = length(helm_release.portal) == 0 && length(helm_release.oauth2_proxy) == 0
    error_message = "A missing portal_client_id must not fail: there is no portal then."
  }
}

run "public_gateway_follows_public_hosts" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        public_hosts         = { chat = "agents.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = yamldecode(helm_release.gateway.values[0]).public == {
      enabled               = true
      chatHost              = "agents.example.org"
      publicIpName          = "pip-agtevt"
      publicIpResourceGroup = "rg-agtevt"
      acmeEmail             = "acme@example.org"
      gatewayClientId       = "11111111-0000-0000-0000-000000000002"
    }
    error_message = "The chart must get the chat host, the static IP and its group, the ACME e-mail and the public identity of phase 1."
  }
  # cert-manager creates the challenge route next to the Certificate, in the
  # Gateway namespace.
  assert {
    condition = (
      length(kubernetes_labels.public_gateway_namespace) == 1 &&
      kubernetes_labels.public_gateway_namespace[0].kind == "Namespace" &&
      kubernetes_labels.public_gateway_namespace[0].metadata[0].name == "agentgateway-system" &&
      kubernetes_labels.public_gateway_namespace[0].labels == tomap({ "agentic.io/public" = "true" })
    )
    error_message = "The Gateway namespace must be allowed to attach routes to the public Gateway."
  }
  assert {
    condition = (
      yamldecode(helm_release.librechat_support.values[0]).chatHost == "agents.example.org" &&
      yamldecode(helm_release.librechat.values[0]).librechat.configEnv.DOMAIN_CLIENT == "https://agents.example.org" &&
      yamldecode(helm_release.librechat.values[0]).librechat.configEnv.DOMAIN_SERVER == "https://agents.example.org"
    )
    error_message = "LibreChat must be routed and must build its links on the public chat host."
  }
  assert {
    condition = (
      length(kubernetes_labels.librechat_namespace) == 1 &&
      kubernetes_labels.librechat_namespace[0].kind == "Namespace" &&
      kubernetes_labels.librechat_namespace[0].metadata[0].name == "librechat" &&
      kubernetes_labels.librechat_namespace[0].labels == tomap({ "agentic.io/public" = "true" })
    )
    error_message = "The librechat namespace must be allowed to attach its route to the public Gateway."
  }
}

run "models_defaults" {
  command = plan

  assert {
    condition = (
      helm_release.models.name == "models" &&
      helm_release.models.namespace == "agentgateway-system" &&
      helm_release.models.repository == null &&
      endswith(helm_release.models.chart, "/charts/models") &&
      helm_release.models.version == yamldecode(file("${helm_release.models.chart}/Chart.yaml")).version &&
      helm_release.models.wait == true &&
      helm_release.models.atomic == true
    )
    error_message = "models must install the local chart, at its version, in agentgateway-system."
  }
  assert {
    condition = jsonencode(yamldecode(helm_release.models.values[0])) == jsonencode({
      foundry = {
        resourceName = "aif-agtevt"
        projectName  = "proj-agtevt"
        models = [
          { name = "gpt-high-foundry", publishedName = "gpt-high-foundry", deployment = "gpt-high" },
          { name = "gpt-medium-foundry", publishedName = "gpt-medium-foundry", deployment = "gpt-medium" },
          { name = "gpt-light-foundry", publishedName = "gpt-light-foundry", deployment = "gpt-light" },
        ]
      }
      local = {
        enabled       = true
        name          = "phi-4-mini-local-gpu"
        publishedName = "Phi-4-mini-local-gpu"
        baseUrl       = "http://phi-4-mini.local-model.svc.cluster.local/v1"
        servedModel   = "phi-4-mini-instruct"
        stopped       = true
      }
      scaleway = { enabled = false }
    })
    error_message = "By default the chart gets the three Foundry models and the local one, stopped."
  }
  assert {
    condition     = jsonencode(output.published_models) == jsonencode(["gpt-high-foundry", "gpt-medium-foundry", "gpt-light-foundry", "Phi-4-mini-local-gpu"])
    error_message = "published_models must list the Foundry aliases, from high to light, then the local model."
  }
}

# The fallback models keep the aliases: callers see the same names.
run "published_names_survive_the_model_fallback" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        models = {
          gpt-high   = { deployment = "gpt-5.6-sol", model_name = "gpt-5.6-sol", sku_name = "GlobalStandard" }
          gpt-medium = { deployment = "gpt-5.6-terra", model_name = "gpt-5.6-terra", sku_name = "DataZoneStandard" }
          gpt-light  = { deployment = "gpt-5.6-luna", model_name = "gpt-5.6-luna", sku_name = "DataZoneStandard" }
        }
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition     = jsonencode(output.published_models) == jsonencode(["gpt-high-foundry", "gpt-medium-foundry", "gpt-light-foundry", "Phi-4-mini-local-gpu"])
    error_message = "The published names must not depend on the models behind the aliases."
  }
  assert {
    condition = jsonencode([for m in yamldecode(helm_release.models.values[0]).foundry.models : m.deployment]) == jsonencode(
      ["gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna"]
    )
    error_message = "The chart must get the deployment behind each alias."
  }
}

run "extra_models" {
  command = plan

  variables {
    kaito_model    = null
    local_model    = { name = "Qwen3.5", base_url = "http://workspace.kaito.svc.cluster.local/v1", served_model = "qwen" }
    scaleway_model = { name = "mistral", base_url = "https://api.scaleway.ai/v1", served_model = "mistral-small" }
  }

  assert {
    condition = jsonencode(output.published_models) == jsonencode([
      "gpt-high-foundry", "gpt-medium-foundry", "gpt-light-foundry", "Qwen3.5-local-gpu", "mistral-scaleway",
    ])
    error_message = "published_models must list Foundry, then the local model, then Scaleway."
  }
  assert {
    condition = jsonencode(yamldecode(helm_release.models.values[0]).local) == jsonencode({
      enabled       = true
      name          = "qwen3-5-local-gpu"
      publishedName = "Qwen3.5-local-gpu"
      baseUrl       = "http://workspace.kaito.svc.cluster.local/v1"
      servedModel   = "qwen"
    })
    error_message = "The chart must get the local model, under a DNS-1123 object name."
  }
  assert {
    condition = jsonencode(yamldecode(helm_release.models.values[0]).scaleway) == jsonencode({
      enabled       = true
      name          = "mistral-scaleway"
      publishedName = "mistral-scaleway"
      baseUrl       = "https://api.scaleway.ai/v1"
      servedModel   = "mistral-small"
      keyVaultUrl   = "https://kv-agtevt.vault.azure.net/"
      tenantId      = "00000000-0000-0000-0000-000000000000"
    })
    error_message = "The chart must get the Scaleway model, the vault and the tenant, and no key."
  }
  assert {
    condition     = output.scaleway_published_name == "mistral-scaleway"
    error_message = "Test-Platform.ps1 must know the published name of the Scaleway model."
  }
}

run "other_aliases_follow_in_order" {
  command = plan

  # The default agents call gpt-medium, which is missing here.
  variables {
    kagent_enabled = false
  }

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        models = {
          audio     = { deployment = "audio" }
          gpt-light = { deployment = "gpt-light" }
          embed     = { deployment = "embed" }
          gpt-high  = { deployment = "gpt-high" }
        }
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition     = jsonencode(output.published_models) == jsonencode(["gpt-high-foundry", "gpt-light-foundry", "audio-foundry", "embed-foundry", "Phi-4-mini-local-gpu"])
    error_message = "The three known aliases come first, then the others sorted."
  }
}

run "librechat_support_release" {
  command = plan

  assert {
    condition = (
      helm_release.librechat_support.name == "librechat-support" &&
      helm_release.librechat_support.namespace == "librechat" &&
      helm_release.librechat_support.create_namespace == true &&
      helm_release.librechat_support.repository == null &&
      endswith(helm_release.librechat_support.chart, "/charts/librechat-support") &&
      helm_release.librechat_support.version == yamldecode(file("${helm_release.librechat_support.chart}/Chart.yaml")).version &&
      helm_release.librechat_support.wait == true &&
      helm_release.librechat_support.atomic == true
    )
    error_message = "librechat-support must install the local chart, at its version, and create the librechat namespace."
  }
  assert {
    condition = jsonencode(yamldecode(helm_release.librechat_support.values[0])) == jsonencode({
      keyVaultUrl      = "https://kv-agtevt.vault.azure.net/"
      tenantId         = "00000000-0000-0000-0000-000000000000"
      identityClientId = "11111111-0000-0000-0000-000000000003"
      chatHost         = ""
    })
    error_message = "The chart must get the vault, the tenant and the librechat identity of phase 1, and no host."
  }
  assert {
    condition     = length(kubernetes_labels.librechat_namespace) == 0
    error_message = "Without public_hosts the librechat namespace is not opened to the public Gateway."
  }
}

run "librechat_release" {
  command = plan

  assert {
    condition = (
      helm_release.librechat.name == "librechat" &&
      helm_release.librechat.namespace == "librechat" &&
      helm_release.librechat.repository == "oci://ghcr.io/librechat-ai/librechat-chart" &&
      helm_release.librechat.chart == "librechat" &&
      helm_release.librechat.version == "3.2.4" &&
      helm_release.librechat.wait == true &&
      helm_release.librechat.atomic == true &&
      helm_release.librechat.timeout == 600
    )
    error_message = "LibreChat must be the official chart 3.2.4, given ten minutes to start and rolled back otherwise."
  }
  # A plan does not show depends_on: read it in the body of the resource.
  assert {
    condition = strcontains(
      split("\n}\n", split("resource \"helm_release\" \"${helm_release.librechat.name}\" {", file("librechat.tf"))[1])[0],
      "depends_on = [helm_release.librechat_support, helm_release.agents]",
    )
    error_message = "LibreChat must come after the release that creates its Secrets, and after the agents it offers."
  }
  # Without configEnv and configYamlContent, checked below.
  assert {
    condition = jsonencode(merge(yamldecode(helm_release.librechat.values[0]), { librechat = null })) == jsonencode({
      fullnameOverride  = "librechat"
      global            = { librechat = { existingSecretName = "librechat-credentials-env" } }
      ingress           = { enabled = false }
      librechat         = null
      librechat-rag-api = { enabled = false }
      meilisearch       = { auth = { existingMasterKeySecret = "librechat-meilisearch" } }
      mongodb = {
        auth           = { existingSecret = "librechat-mongodb" }
        updateStrategy = { type = "Recreate" }
      }
      updateStrategy = { type = "Recreate" }
    })
    error_message = "Each workload must read its own Secret, the two with a disk must stop before they restart, the Service is librechat, no ingress nor RAG."
  }
  assert {
    condition = yamldecode(helm_release.librechat.values[0]).librechat.configEnv == {
      DOMAIN_CLIENT             = "http://localhost:3080"
      DOMAIN_SERVER             = "http://localhost:3080"
      ALLOW_EMAIL_LOGIN         = "false"
      ALLOW_REGISTRATION        = "false"
      ALLOW_SOCIAL_LOGIN        = "true"
      ALLOW_SOCIAL_REGISTRATION = "true"
      OPENID_ISSUER             = "https://login.microsoftonline.com/00000000-0000-0000-0000-000000000000/v2.0"
      OPENID_CLIENT_ID          = "33333333-0000-0000-0000-000000000002"
      OPENID_CALLBACK_URL       = "/oauth/openid/callback"
      OPENID_SCOPE              = "openid profile email offline_access api://33333333-0000-0000-0000-000000000001/agents.invoke"
      OPENID_AUDIENCE           = "33333333-0000-0000-0000-000000000001"
      OPENID_REUSE_TOKENS       = "true"
      OPENID_AUTO_REDIRECT      = "true"
      OPENID_USERNAME_CLAIM     = "preferred_username"
    }
    error_message = "LibreChat must sign users in with Entra ID only, on localhost without public_hosts. No secret belongs here."
  }
  assert {
    condition = (
      yamldecode(helm_release.librechat.values[0]).librechat.configEnv.OPENID_AUDIENCE ==
      yamldecode(helm_release.gateway.values[0]).gatewayApiAudience
    )
    error_message = "LibreChat and the JWT policy of the gateway must expect the same audience."
  }
  assert {
    condition = contains(
      split(" ", yamldecode(helm_release.librechat.values[0]).librechat.configEnv.OPENID_SCOPE),
      data.terraform_remote_state.azure.outputs.gateway_scope,
    )
    error_message = "LibreChat must request the gateway scope: the access token is for Microsoft Graph otherwise."
  }
}

run "librechat_yaml" {
  command = plan

  # The whole file: one endpoint, the gateway, with the token of the user, and
  # the agents as one MCP server behind the same gateway.
  assert {
    condition = jsonencode(yamldecode(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent)) == jsonencode({
      version = "1.3.19"
      cache   = true
      endpoints = {
        custom = [{
          name    = "Passerelle"
          apiKey  = "unused"
          baseURL = output.gateway_base_url
          headers = { Authorization = "Bearer {{LIBRECHAT_OPENID_ACCESS_TOKEN}}" }
          models = {
            fetch   = true
            default = output.published_models
          }
          titleConvo        = true
          titleModel        = "gpt-light-foundry"
          modelDisplayLabel = "Passerelle"
        }]
      }
      mcpSettings = {
        allowedAddresses = ["ai-gateway.agentgateway-system.svc.cluster.local:80"]
      }
      mcpServers = {
        kagent = {
          type               = "streamable-http"
          url                = "http://ai-gateway.agentgateway-system.svc.cluster.local/mcp"
          headers            = { Authorization = "Bearer {{LIBRECHAT_OPENID_ACCESS_TOKEN}}" }
          timeout            = 300000
          serverInstructions = "Ces outils listent les agents de la plateforme et envoient une question à l'un d'eux."
        }
      }
    })
    error_message = "librechat.yaml must hold one endpoint and one MCP server: the internal gateway, called with the access token of the user."
  }
  assert {
    condition = !can(regex(
      "services\\.ai\\.azure\\.com|openai\\.azure\\.com",
      yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent,
    ))
    error_message = "LibreChat must never call Foundry directly."
  }
  assert {
    condition = contains(
      output.published_models,
      yamldecode(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent).endpoints.custom[0].titleModel,
    )
    error_message = "Titles must come from a model the gateway publishes."
  }
}

run "librechat_reaches_the_agents_through_the_gateway" {
  command = plan

  assert {
    condition = (
      yamldecode(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent).mcpServers.kagent.type == "streamable-http" &&
      yamldecode(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent).mcpServers.kagent.url ==
      "${trimsuffix(output.gateway_base_url, "/v1")}/mcp"
    )
    error_message = "LibreChat must reach the agents at /mcp on the internal gateway."
  }
  assert {
    condition     = yamldecode(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent).mcpServers.kagent.headers == { Authorization = "Bearer {{LIBRECHAT_OPENID_ACCESS_TOKEN}}" }
    error_message = "The MCP calls must carry the access token of the signed-in user, and nothing else."
  }
  # Milliseconds: an agent answers in one piece, after all its model and tool calls.
  assert {
    condition     = yamldecode(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent).mcpServers.kagent.timeout == 300000
    error_message = "A call to an agent must be given five minutes."
  }
  # LibreChat blocks private addresses unless host:port is listed here.
  assert {
    condition = jsonencode(yamldecode(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent).mcpSettings) == jsonencode({
      allowedAddresses = ["${trimsuffix(trimprefix(output.gateway_base_url, "http://"), "/v1")}:80"]
    })
    error_message = "The gateway, and only it, must be exempted from the private address block."
  }
}

run "librechat_has_no_mcp_server_when_kagent_is_disabled" {
  command = plan

  variables {
    kagent_enabled = false
  }

  assert {
    condition     = jsonencode(keys(yamldecode(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent))) == jsonencode(["cache", "endpoints", "version"])
    error_message = "With kagent_enabled = false librechat.yaml must hold no MCP setting."
  }
  assert {
    condition = (
      !strcontains(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent, "mcp") &&
      endswith(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent, "modelDisplayLabel: Passerelle\n")
    )
    error_message = "With kagent_enabled = false the file must end as it did without agents."
  }
}

# The gateway checks the token and filters the tools: going around it would
# expose every tool of kagent.
run "the_mcp_url_is_never_the_kagent_service" {
  command = plan

  assert {
    condition = (
      strcontains(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent, "/mcp") &&
      !strcontains(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent, "kagent-controller")
    )
    error_message = "LibreChat must never call the kagent controller directly."
  }
}

run "librechat_title_model_without_gpt_light" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        models               = { gpt-medium = { deployment = "gpt-medium" }, gpt-high = { deployment = "gpt-high" } }
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition     = yamldecode(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent).endpoints.custom[0].titleModel == "gpt-high-foundry"
    error_message = "Without gpt-light, titles must come from the first published model."
  }
}

run "librechat_needs_a_published_model" {
  command = plan

  # The default agents call gpt-medium, which is missing here.
  variables {
    kagent_enabled = false
    kaito_model    = null
  }

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        models               = {}
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  expect_failures = [helm_release.librechat]
}

# -----------------------------------------------------------------------------
# kagent
# -----------------------------------------------------------------------------
run "kagent_defaults" {
  command = plan

  assert {
    condition = (
      var.kagent_enabled == true &&
      var.agent_token_limit_per_hour == 200000 &&
      var.mcp_request_limit_per_user_per_minute == 30
    )
    error_message = "kagent must be on by default, with the documented limits."
  }
  assert {
    condition = (
      local.kagent_namespace == "kagent" &&
      local.substrate_namespace == "ate-system" &&
      local.podcert_namespace == "podcertificate-controller-system" &&
      local.portal_namespace == "portal" &&
      local.substrate_issuer == "https://idp.ate-system.svc" &&
      local.kagent_host == null
    )
    error_message = "The namespaces and the issuer are imposed by the upstream charts; no kagent host without public_hosts."
  }
  assert {
    condition = jsonencode(local.agent_audiences) == jsonencode({
      cluster-observer = "agent-cluster-observer"
      platform-guide   = "agent-platform-guide"
    })
    error_message = "Each agent has its own token audience, agent-<name>."
  }
  assert {
    condition     = jsonencode(output.agents) == jsonencode(["cluster-observer", "platform-guide"])
    error_message = "The agents output must list the agent names."
  }
  assert {
    condition = alltrue([
      for agent in values(var.agents) :
      agent.model_alias == "gpt-medium" && length(agent.description) > 0 && length(agent.system_prompt) > 0
    ])
    error_message = "The default agents call gpt-medium and say what they are."
  }
}

run "kagent_host_follows_public_hosts" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition     = local.kagent_host == "kagent.example.org"
    error_message = "kagent_host must be the kagent public host of phase 1."
  }
  assert {
    condition     = yamldecode(helm_release.kagent[0].values[0]).ui.externalUrl == "https://kagent.example.org"
    error_message = "kagent must build its links on its public host."
  }
}

run "kagent_namespaces_carry_the_expected_labels" {
  command = plan

  assert {
    condition = (
      length(kubernetes_namespace_v1.kagent) == 1 &&
      kubernetes_namespace_v1.kagent[0].metadata[0].name == "kagent" &&
      kubernetes_namespace_v1.kagent[0].metadata[0].labels == tomap({
        "pod-security.kubernetes.io/enforce" = "privileged"
        "ate.dev/api-access"                 = "true"
      })
    )
    error_message = "kagent runs the privileged workers and must reach the Substrate API."
  }
  assert {
    condition = (
      length(kubernetes_namespace_v1.substrate) == 1 &&
      kubernetes_namespace_v1.substrate[0].metadata[0].name == "ate-system" &&
      kubernetes_namespace_v1.substrate[0].metadata[0].labels == tomap({
        "pod-security.kubernetes.io/enforce" = "privileged"
      })
    )
    error_message = "ate-system needs Pod Security privileged: atelet uses the host."
  }
  assert {
    condition = (
      length(kubernetes_namespace_v1.podcert) == 1 &&
      kubernetes_namespace_v1.podcert[0].metadata[0].name == "podcertificate-controller-system" &&
      length(coalesce(kubernetes_namespace_v1.podcert[0].metadata[0].labels, {})) == 0
    )
    error_message = "The podcert namespace takes no security label."
  }
}

run "kagent_crds_are_pinned" {
  command = plan

  assert {
    condition = (
      length(helm_release.kagent_crds) == 1 &&
      helm_release.kagent_crds[0].name == "kagent-crds" &&
      helm_release.kagent_crds[0].namespace == "kagent" &&
      helm_release.kagent_crds[0].repository == "oci://ghcr.io/kagent-dev/kagent/helm" &&
      helm_release.kagent_crds[0].chart == "kagent-crds" &&
      helm_release.kagent_crds[0].version == "1.1.1" &&
      helm_release.kagent_crds[0].wait == true &&
      helm_release.kagent_crds[0].atomic == true
    )
    error_message = "kagent-crds must be 1.1.1 from ghcr.io, atomic, in kagent."
  }
  assert {
    condition = (
      length(helm_release.substrate_crds) == 1 &&
      helm_release.substrate_crds[0].name == "substrate-crds" &&
      helm_release.substrate_crds[0].namespace == "ate-system" &&
      helm_release.substrate_crds[0].repository == "oci://ghcr.io/kagent-dev/substrate/helm" &&
      helm_release.substrate_crds[0].chart == "substrate-crds" &&
      helm_release.substrate_crds[0].version == "1.1.0" &&
      helm_release.substrate_crds[0].wait == true &&
      helm_release.substrate_crds[0].atomic == true
    )
    error_message = "substrate-crds must be 1.1.0 from ghcr.io, atomic, in ate-system."
  }
  # A plan does not show depends_on: read it in the body of the resources.
  assert {
    condition = alltrue([
      for name in [helm_release.kagent_crds[0].name, helm_release.substrate_crds[0].name] : alltrue([
        for dependency in [
          "helm_release.agentgateway,",
          "kubernetes_namespace_v1.kagent,",
          "kubernetes_namespace_v1.substrate,",
          "kubernetes_namespace_v1.podcert,",
          ] : strcontains(
          split("\n}\n", split("resource \"helm_release\" \"${replace(name, "-", "_")}\" {", file("kagent.tf"))[1])[0],
          dependency,
        )
      ])
    ])
    error_message = "The CRDs come after agentgateway and the three namespaces."
  }
}

run "kagent_bootstrap_release" {
  command = plan

  assert {
    condition = (
      length(helm_release.kagent_bootstrap) == 1 &&
      helm_release.kagent_bootstrap[0].name == "kagent-bootstrap" &&
      helm_release.kagent_bootstrap[0].namespace == "kagent" &&
      helm_release.kagent_bootstrap[0].repository == null &&
      endswith(helm_release.kagent_bootstrap[0].chart, "/charts/kagent-bootstrap") &&
      helm_release.kagent_bootstrap[0].version == yamldecode(file("${helm_release.kagent_bootstrap[0].chart}/Chart.yaml")).version &&
      helm_release.kagent_bootstrap[0].wait == true &&
      helm_release.kagent_bootstrap[0].wait_for_jobs == true &&
      helm_release.kagent_bootstrap[0].atomic == true &&
      helm_release.kagent_bootstrap[0].timeout == 600
    )
    error_message = "kagent-bootstrap must install the local chart, at its version, in kagent, and wait for its Jobs."
  }
  assert {
    condition = jsonencode(yamldecode(helm_release.kagent_bootstrap[0].values[0])) == jsonencode({
      keyVaultUrl = "https://kv-agtevt.vault.azure.net/"
      tenantId    = "00000000-0000-0000-0000-000000000000"
      clientIds = {
        kagent    = "11111111-0000-0000-0000-000000000004"
        substrate = "11111111-0000-0000-0000-000000000005"
        dbPrep    = "11111111-0000-0000-0000-000000000006"
      }
      clusterIssuer = "https://francecentral.oic.prod-aks.azure.com/tenant/cluster/"
      postgres = {
        host      = "pg-agtevt.postgres.database.azure.com"
        adminUser = "id-agtevt-db-prep"
      }
      callers = {
        portalNamespace  = "portal"
        proxyInstance    = "oauth2-proxy-kagent"
        gatewayNamespace = "agentgateway-system"
        gatewayName      = "ai-gateway"
      }
    })
    error_message = "The chart must get the vault, the three identities, the issuer of the cluster and the PostgreSQL server of phase 1, and who may reach kagent."
  }
  # A plan does not show depends_on: read it in the body of the resource.
  assert {
    condition = alltrue([
      for dependency in [
        "kubernetes_namespace_v1.kagent,",
        "kubernetes_namespace_v1.substrate,",
        "kubernetes_namespace_v1.podcert,",
        "helm_release.external_secrets,",
        "helm_release.kagent_crds,",
        "helm_release.substrate_crds,",
        ] : strcontains(
        split("\n}\n", split("resource \"helm_release\" \"${replace(helm_release.kagent_bootstrap[0].name, "-", "_")}\" {", file("kagent.tf"))[1])[0],
        dependency,
      )
    ])
    error_message = "kagent-bootstrap comes after External Secrets, the namespaces and the CRDs."
  }
}

run "substrate_releases_are_pinned_and_ordered" {
  command = plan

  assert {
    condition = alltrue([
      for r in [helm_release.substrate_podcert[0], helm_release.substrate_atelet[0], helm_release.substrate[0]] :
      r.repository == "oci://ghcr.io/kagent-dev/substrate/helm" && r.version == "1.1.0" && r.chart == r.name &&
      r.wait == true && r.atomic == true && r.timeout == 600
    ])
    error_message = "The three Substrate releases must be 1.1.0 from ghcr.io, atomic, with ten minutes."
  }
  # The names matter: substrate-atelet names its objects after the release "substrate".
  assert {
    condition = (
      helm_release.substrate_podcert[0].name == "substrate-podcert" &&
      helm_release.substrate_podcert[0].namespace == "podcertificate-controller-system" &&
      helm_release.substrate_atelet[0].name == "substrate-atelet" &&
      helm_release.substrate_atelet[0].namespace == "ate-system" &&
      helm_release.substrate[0].name == "substrate" &&
      helm_release.substrate[0].namespace == "ate-system" &&
      helm_release.substrate[0].wait_for_jobs == true
    )
    error_message = "Each release goes to the namespace of the upstream install, and substrate waits for its bucket Job."
  }
  # A plan does not show depends_on: read it in the body of the resources.
  assert {
    condition = (
      helm_release.substrate[0].name == "substrate" &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"substrate_podcert\" {", file("kagent.tf"))[1])[0], "depends_on = [helm_release.kagent_bootstrap]") &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"substrate_atelet\" {", file("kagent.tf"))[1])[0], "helm_release.substrate_podcert,") &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"substrate_atelet\" {", file("kagent.tf"))[1])[0], "kubernetes_secret_v1.rustfs_credentials,") &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"substrate\" {", file("kagent.tf"))[1])[0], "depends_on = [helm_release.substrate_atelet]")
    )
    error_message = "Order: kagent-bootstrap, substrate-podcert, substrate-atelet (after the RustFS Secret), substrate."
  }
}

# The values only the kagent CLI sets, and RustFS. Whole documents: a value
# added here, a client certificate for PostgreSQL for instance, fails the test.
run "substrate_values_match_the_installer" {
  command = plan

  assert {
    condition = jsonencode(yamldecode(helm_release.substrate[0].values[0])) == jsonencode({
      preview = ["PerTemplateSnapshotLocation", "GoldenEgressPolicy"]
      ateApi = {
        authorization = {
          bootstrapOwners = [
            "spiffe://cluster.local/ns/kagent/sa/kagent-controller",
            "system:serviceaccount:ate-system:ate-client",
          ]
        }
      }
      atenetRouter       = { ingressAllowedSPIFFEIDs = ["spiffe://cluster.local/ns/kagent/sa/kagent-controller"] }
      atenetEgress       = { serviceDNSHostname = "*.kagent.svc" }
      credentialProvider = { namespacePolicies = [{ atespace = "kagent", allowedNamespaces = ["kagent"] }] }
      atelet             = { enabled = false }
      rustfs             = { enabled = true, storageSize = "5Gi" }
    })
    error_message = "substrate must get the values the kagent CLI sets, and RustFS with 5Gi."
  }
  assert {
    condition = jsonencode(yamldecode(helm_release.substrate_atelet[0].values[0])) == jsonencode({
      preview = ["PerTemplateSnapshotLocation", "GoldenEgressPolicy"]
      objectStore = {
        backend           = "s3"
        endpoint          = "http://rustfs.ate-system.svc:9000"
        region            = "us-east-1"
        pathStyle         = true
        credentialsSecret = "kagent-rustfs-credentials"
      }
    })
    error_message = "substrate-atelet must get the same preview gates and the bundled RustFS."
  }
}

run "rustfs_keys_are_not_in_the_plan" {
  command = plan

  assert {
    condition = alltrue([
      for v in helm_release.substrate[0].values : !can(yamldecode(v).rustfs.accessKey) && !can(yamldecode(v).rustfs.secretKey)
    ])
    error_message = "The RustFS keys must not be in the values."
  }
  assert {
    condition     = helm_release.substrate[0].set == null
    error_message = "The RustFS keys must not be in set, which the plan shows."
  }
  assert {
    condition = jsonencode(nonsensitive([for s in helm_release.substrate[0].set_sensitive : s.name])) == jsonencode([
      "rustfs.accessKey", "rustfs.secretKey",
    ])
    error_message = "The RustFS keys must go through set_sensitive."
  }
}

# Applied against the mocks: the generated keys are unknown in a plan.
run "atelet_reads_the_credentials_secret" {
  command = apply

  assert {
    condition = (
      kubernetes_secret_v1.rustfs_credentials[0].metadata[0].name == yamldecode(helm_release.substrate_atelet[0].values[0]).objectStore.credentialsSecret &&
      kubernetes_secret_v1.rustfs_credentials[0].metadata[0].name == "kagent-rustfs-credentials" &&
      kubernetes_secret_v1.rustfs_credentials[0].metadata[0].namespace == helm_release.substrate_atelet[0].namespace
    )
    error_message = "atelet must read the Secret kagent-rustfs-credentials of its namespace."
  }
  # The same two keys for atelet and for the RustFS server of the substrate release.
  assert {
    condition = nonsensitive(
      jsonencode(kubernetes_secret_v1.rustfs_credentials[0].data) == jsonencode({
        AWS_ACCESS_KEY_ID     = random_password.rustfs_access_key[0].result
        AWS_SECRET_ACCESS_KEY = random_password.rustfs_secret_key[0].result
      }) &&
      jsonencode([for s in helm_release.substrate[0].set_sensitive : s.value]) == jsonencode([
        random_password.rustfs_access_key[0].result,
        random_password.rustfs_secret_key[0].result,
      ])
    )
    error_message = "The Secret and the substrate release must hold the same two keys."
  }
  assert {
    condition = alltrue([
      for p in [random_password.rustfs_access_key[0], random_password.rustfs_secret_key[0]] : p.length == 32 && p.special == false
    ]) && nonsensitive(random_password.rustfs_access_key[0].result != random_password.rustfs_secret_key[0].result)
    error_message = "Two different keys of 32 alphanumeric characters."
  }
}

run "gateway_values_carry_the_agents" {
  command = plan

  variables {
    agents = {
      writer = { description = "Writes.", system_prompt = "Write." }
      reader = { description = "Reads.", system_prompt = "Read." }
    }
    agent_token_limit_per_hour            = 3000000
    mcp_request_limit_per_user_per_minute = 12
  }

  # The whole document: without public hosts there is no kagent host either.
  assert {
    condition = jsonencode(yamldecode(helm_release.gateway.values[1])) == jsonencode({
      agents = {
        enabled           = true
        issuer            = "https://idp.ate-system.svc"
        audiences         = ["agent-reader", "agent-writer"]
        tokenLimitPerHour = 3000000
      }
      kagentMcp = {
        enabled                  = true
        host                     = "kagent-controller.kagent.svc.cluster.local"
        requestsPerUserPerMinute = 12
      }
      public = {}
    })
    error_message = "The gateway must accept one audience per agent, limit it, and open the MCP endpoint of kagent."
  }
}

# The phase 1 state publishes a kagent host here: the switch alone must hide it.
run "gateway_values_are_those_of_plan_2_when_disabled" {
  command = plan

  variables {
    kagent_enabled = false
    kaito_model    = null
  }

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition     = length(helm_release.gateway.values) == 1
    error_message = "With kagent_enabled = false the gateway chart gets the values of the platform alone."
  }
  assert {
    condition = jsonencode(yamldecode(helm_release.gateway.values[0])) == jsonencode({
      tenantId           = "00000000-0000-0000-0000-000000000000"
      gatewayApiAudience = "33333333-0000-0000-0000-000000000001"
      gatewayClientId    = "11111111-0000-0000-0000-000000000001"
      limits = {
        tokensPerUserPerHour     = 200000
        requestsPerUserPerMinute = 60
      }
      metricsUserLabel = true
      metrics          = { models = [{ name = "gpt-light-foundry", family = "foundry" }] }
      modelCosts       = {}
      public = {
        enabled               = true
        chatHost              = "agents.example.org"
        publicIpName          = "pip-agtevt"
        publicIpResourceGroup = "rg-agtevt"
        acmeEmail             = "acme@example.org"
        gatewayClientId       = "11111111-0000-0000-0000-000000000002"
      }
    })
    error_message = "With kagent_enabled = false nothing about kagent may reach the gateway chart."
  }
}

run "kagent_host_reaches_the_gateway_only_when_public" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition     = jsonencode(yamldecode(helm_release.gateway.values[1]).public) == jsonencode({ kagentHost = "kagent.example.org" })
    error_message = "The public Gateway must get the kagent host of phase 1. Without one, see gateway_values_carry_the_agents."
  }
}

run "gateway_listens_for_grafana_only_with_monitoring" {
  command = plan

  variables {
    kagent_enabled = false
  }

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org", grafana = "grafana.example.org", registry = "registry.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  # kagent is off: the host of Grafana does not depend on it.
  assert {
    condition     = yamldecode(helm_release.gateway.values[0]).public.grafanaHost == "grafana.example.org"
    error_message = "The public Gateway must get the Grafana host of phase 1, with or without kagent."
  }
  assert {
    condition     = yamldecode(helm_release.gateway.values[0]).public.registryHost == "registry.example.org"
    error_message = "The public Gateway must get the registry host of phase 1, with or without kagent."
  }
}

run "gateway_does_not_listen_for_grafana_without_monitoring" {
  command = plan

  variables {
    monitoring_enabled = false
  }

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org", grafana = "grafana.example.org", registry = "registry.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition     = !can(yamldecode(helm_release.gateway.values[0]).public.grafanaHost)
    error_message = "With monitoring_enabled = false no listener may wait for Grafana."
  }
  assert {
    condition     = yamldecode(helm_release.gateway.values[0]).public.registryHost == "registry.example.org"
    error_message = "The listener of the registry does not depend on the monitoring."
  }
  assert {
    condition     = output.grafana_host == null
    error_message = "A Grafana that is not installed has no public host to check."
  }
}

# The gateway reads the keys of the agents from Substrate. A plan does not show
# depends_on: read it in the body of the resource.
run "gateway_waits_for_substrate" {
  command = plan

  assert {
    condition = (
      helm_release.gateway.name == "gateway" &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"gateway\" {", file("gateway.tf"))[1])[0], "helm_release.substrate,")
    )
    error_message = "gateway must be installed after substrate."
  }
}

run "kagent_is_pinned_and_in_trusted_proxy_mode" {
  command = plan

  assert {
    condition = (
      length(helm_release.kagent) == 1 &&
      helm_release.kagent[0].name == "kagent" &&
      helm_release.kagent[0].namespace == "kagent" &&
      helm_release.kagent[0].repository == "oci://ghcr.io/kagent-dev/kagent/helm" &&
      helm_release.kagent[0].chart == "kagent" &&
      helm_release.kagent[0].version == "1.1.1" &&
      helm_release.kagent[0].wait == true &&
      helm_release.kagent[0].atomic == true &&
      helm_release.kagent[0].timeout == 600
    )
    error_message = "kagent must be 1.1.1 from ghcr.io, atomic, in kagent."
  }
  assert {
    condition = (
      yamldecode(helm_release.kagent[0].values[0]).config.server.auth.mode == "trusted-proxy" &&
      yamldecode(helm_release.kagent[0].values[0]).config.server.auth.userIdClaim == "oid"
    )
    error_message = "The default mode authenticates nobody: kagent must read the user from the token, by oid."
  }
  # The whole document: a value this chart does not know has no effect and gives
  # no error, so nothing may slip in.
  assert {
    condition = jsonencode(yamldecode(helm_release.kagent[0].values[0])) == jsonencode({
      controller = { substrateClientCertificate = { enabled = true } }
      config = {
        server = { auth = { mode = "trusted-proxy", userIdClaim = "oid" } }
        substrate = {
          apiEndpoint = "dns:///api.ate-system.svc:443"
          routerUrl   = "https://atenet-router.ate-system.svc:443"
        }
        runtimeDefaults = { builtinTools = { disableBash = true } }
      }
      harnesses = { enabled = false }
      providers = null
      substrateWorkerPool = {
        create      = true
        workerImage = "ghcr.io/kagent-dev/substrate/ateworker-gvisor:v1.1.0"
        template = {
          resources = {
            requests = { cpu = "250m", memory = "512Mi" }
            limits   = { cpu = "2", memory = "2Gi" }
          }
        }
      }
      ui       = { auth = { ssoRedirectPath = "/oauth2/start" } }
      examples = { enabled = false }
      "kagent-tools" = {
        enabled = true
        tools   = { enabledTools = ["k8s"], args = ["--read-only"] }
        rbac    = { readOnly = true, namespaces = ["kagent", "agentgateway-system", "librechat"] }
      }
      "oauth2-proxy" = { enabled = false }
    })
    error_message = "kagent must get the values the kagent CLI sets, and nothing for its public URL without public_hosts."
  }
  # The tools get rights in the librechat namespace, which librechat-support
  # creates. The network policies must be there before the controller.
  assert {
    condition = alltrue([
      for dependency in ["helm_release.kagent_bootstrap,", "helm_release.substrate,", "helm_release.librechat_support,"] :
      strcontains(split("\n}\n", split("resource \"helm_release\" \"${helm_release.kagent[0].name}\" {", file("kagent.tf"))[1])[0], dependency)
    ])
    error_message = "kagent must be installed after kagent-bootstrap, substrate and librechat-support."
  }
}

# From a shell, an agent could call every tool of the tool server, whatever its
# own list says: Substrate opens the whole origin to it.
run "agents_have_no_shell" {
  command = plan

  assert {
    condition     = try(yamldecode(helm_release.kagent[0].values[0]).config.runtimeDefaults.builtinTools.disableBash, false) == true
    error_message = "The runtime of the agents must not offer its built-in shell."
  }
}

# Two separate switches: readOnly limits the Kubernetes role, --read-only drops
# the tools that write, a shell among them. Both, and the k8s provider only.
run "kagent_tools_are_read_only" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.kagent[0].values[0])["kagent-tools"].rbac.readOnly == true
    error_message = "The Kubernetes role of the tools must be read-only."
  }
  assert {
    condition = (
      jsonencode(yamldecode(helm_release.kagent[0].values[0])["kagent-tools"].tools) ==
      jsonencode({ enabledTools = ["k8s"], args = ["--read-only"] })
    )
    error_message = "The tool server must offer the k8s tools only, started with --read-only."
  }
}

# The pod and Job specs of ate-system carry the RustFS keys in clear.
run "tools_cannot_read_the_substrate_namespace" {
  command = plan

  assert {
    condition = (
      jsonencode(yamldecode(helm_release.kagent[0].values[0])["kagent-tools"].rbac.namespaces) ==
      jsonencode(["kagent", "agentgateway-system", "librechat"])
    )
    error_message = "The tools must read kagent, agentgateway-system and librechat, and nothing else."
  }
  assert {
    condition = alltrue([
      for namespace in yamldecode(helm_release.kagent[0].values[0])["kagent-tools"].rbac.namespaces :
      strcontains(var.agents["cluster-observer"].system_prompt, namespace)
    ])
    error_message = "cluster-observer must know the namespaces it can read."
  }
}

# The harness comes from the agents chart.
run "third_party_harnesses_are_not_rendered" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.kagent[0].values[0]).harnesses == { enabled = false }
    error_message = "The harnesses of the kagent chart must stay off."
  }
}

run "agents_use_the_published_medium_model" {
  command = plan

  assert {
    condition = (
      length(helm_release.agents) == 1 &&
      helm_release.agents[0].name == "agents" &&
      helm_release.agents[0].namespace == "kagent" &&
      helm_release.agents[0].repository == null &&
      endswith(helm_release.agents[0].chart, "/charts/agents") &&
      helm_release.agents[0].version == yamldecode(file("${helm_release.agents[0].chart}/Chart.yaml")).version &&
      helm_release.agents[0].wait == true &&
      helm_release.agents[0].atomic == true
    )
    error_message = "agents must install the local chart, at its version, in kagent."
  }
  assert {
    condition = (
      yamldecode(helm_release.agents[0].values[0]).gatewayBaseUrl == "http://ai-gateway.agentgateway-system.svc.cluster.local/v1" &&
      alltrue([for a in yamldecode(helm_release.agents[0].values[0]).agents : a.model == "gpt-medium-foundry"])
    )
    error_message = "By default the agents must call gpt-medium-foundry through the gateway."
  }
  # The gateway accepts these audiences only.
  assert {
    condition = (
      jsonencode([for a in yamldecode(helm_release.agents[0].values[0]).agents : a.audience]) ==
      jsonencode(yamldecode(helm_release.gateway.values[1]).agents.audiences)
    )
    error_message = "Each agent must use the audience the gateway accepts for it."
  }
}

run "agents_follow_kagent_gateway_and_models" {
  command = plan

  assert {
    condition = alltrue([
      for dependency in ["helm_release.kagent,", "helm_release.gateway,", "helm_release.models,"] :
      strcontains(split("\n}\n", split("resource \"helm_release\" \"${helm_release.agents[0].name}\" {", file("kagent.tf"))[1])[0], dependency)
    ])
    error_message = "agents must be installed after kagent, gateway and models."
  }
}

run "default_agents_are_two" {
  command = plan

  assert {
    condition     = jsonencode([for a in yamldecode(helm_release.agents[0].values[0]).agents : a.name]) == jsonencode(["cluster-observer", "platform-guide"])
    error_message = "The default agents are cluster-observer and platform-guide."
  }
  # Listing tools here, by name: none of them writes, and none reads pod logs.
  assert {
    condition = (
      length(var.agents["platform-guide"].tools) == 0 &&
      var.agents["cluster-observer"].tools == tolist(["k8s_get_resources", "k8s_describe_resource", "k8s_get_events"])
    )
    error_message = "platform-guide has no tool, cluster-observer three that only read."
  }
}

run "agents_may_call_the_other_models" {
  command = plan

  variables {
    kaito_model    = null
    local_model    = { name = "Qwen3.5", base_url = "http://workspace.kaito.svc.cluster.local/v1", served_model = "qwen" }
    scaleway_model = { name = "mistral", base_url = "https://api.scaleway.ai/v1", served_model = "mistral-small" }
    agents = {
      a = { description = "d", system_prompt = "p", model_alias = "gpt-light" }
      b = { description = "d", system_prompt = "p", model_alias = "Qwen3.5" }
      c = { description = "d", system_prompt = "p", model_alias = "mistral" }
    }
  }

  assert {
    condition = jsonencode([for a in yamldecode(helm_release.agents[0].values[0]).agents : a.model]) == jsonencode([
      "gpt-light-foundry", "Qwen3.5-local-gpu", "mistral-scaleway",
    ])
    error_message = "An alias is a Foundry alias, or the name of the local or Scaleway model."
  }
}

run "agents_need_a_published_model" {
  command = plan

  variables {
    agents = { a = { description = "d", system_prompt = "p", model_alias = "gpt-unknown" } }
  }

  expect_failures = [helm_release.agents]
}

run "nothing_from_kagent_when_disabled" {
  command = plan

  variables {
    kagent_enabled = false
  }

  assert {
    condition = (
      length(kubernetes_namespace_v1.kagent) == 0 &&
      length(kubernetes_namespace_v1.substrate) == 0 &&
      length(kubernetes_namespace_v1.podcert) == 0 &&
      length(helm_release.kagent_crds) == 0 &&
      length(helm_release.substrate_crds) == 0 &&
      length(helm_release.kagent_bootstrap) == 0 &&
      length(helm_release.substrate_podcert) == 0 &&
      length(helm_release.substrate_atelet) == 0 &&
      length(helm_release.substrate) == 0 &&
      length(random_password.rustfs_access_key) == 0 &&
      length(random_password.rustfs_secret_key) == 0 &&
      length(kubernetes_secret_v1.rustfs_credentials) == 0 &&
      length(helm_release.kagent) == 0 &&
      length(helm_release.agents) == 0
    )
    error_message = "With kagent_enabled = false nothing of kagent.tf may exist."
  }
  assert {
    condition     = length(local.agent_audiences) == 0 && length(output.agents) == 0
    error_message = "With kagent_enabled = false there is no audience and no agent."
  }
}

run "no_agent_is_needed_when_disabled" {
  command = plan

  variables {
    kagent_enabled = false
    agents         = {}
  }

  assert {
    condition     = length(output.agents) == 0
    error_message = "An empty map of agents must be accepted when kagent is off."
  }
}

run "agent_names_are_validated" {
  command = plan

  variables {
    agents = { Mon_Agent = { description = "d", system_prompt = "p" } }
  }

  expect_failures = [var.agents]
}

run "agent_names_are_at_most_forty_characters" {
  command = plan

  variables {
    agents = { "a-name-of-forty-one-characters-is-too-bad" = { description = "d", system_prompt = "p" } }
  }

  expect_failures = [var.agents]
}

run "at_least_one_agent" {
  command = plan

  variables {
    agents = {}
  }

  expect_failures = [var.agents]
}

run "at_most_sixteen_agents" {
  command = plan

  variables {
    agents = { for i in range(17) : "agent-${i}" => { description = "d", system_prompt = "p" } }
  }

  expect_failures = [var.agents]
}

run "limits_are_bounded" {
  command = plan

  variables {
    agent_token_limit_per_hour            = 0
    mcp_request_limit_per_user_per_minute = 2147483648
  }

  expect_failures = [var.agent_token_limit_per_hour, var.mcp_request_limit_per_user_per_minute]
}

run "limits_are_bounded_on_the_other_side" {
  command = plan

  variables {
    agent_token_limit_per_hour            = 2147483648
    mcp_request_limit_per_user_per_minute = 0
  }

  expect_failures = [var.agent_token_limit_per_hour, var.mcp_request_limit_per_user_per_minute]
}

run "no_portal_without_a_public_host" {
  command = plan

  assert {
    condition = (
      length(kubernetes_namespace_v1.portal) == 0 &&
      length(helm_release.portal) == 0 &&
      length(helm_release.oauth2_proxy) == 0
    )
    error_message = "Without a public host nothing of portal.tf may exist."
  }
}

run "no_portal_without_an_interface" {
  command = plan

  variables {
    kagent_enabled     = false
    monitoring_enabled = false
    registry_enabled   = false
  }

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org", grafana = "grafana.example.org", registry = "registry.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      length(kubernetes_namespace_v1.portal) == 0 &&
      length(helm_release.portal) == 0 &&
      length(helm_release.oauth2_proxy) == 0
    )
    error_message = "With no interface to publish, nothing of portal.tf may exist, public hosts or not."
  }
}

run "portal_exists_without_kagent" {
  command = plan

  variables {
    kagent_enabled     = false
    monitoring_enabled = true
  }

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org", grafana = "grafana.example.org", registry = "registry.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      length(kubernetes_namespace_v1.portal) == 1 &&
      length(helm_release.portal) == 1 &&
      jsonencode(keys(helm_release.oauth2_proxy)) == jsonencode(["grafana", "registry"]) &&
      helm_release.oauth2_proxy["grafana"].name == "oauth2-proxy-grafana"
    )
    error_message = "Without kagent, the portal must stay, for Grafana and the registry only."
  }
  assert {
    condition     = jsonencode(keys(yamldecode(helm_release.portal[0].values[0]).uis)) == jsonencode(["grafana", "registry"])
    error_message = "Without kagent, the portal chart must publish no route to its UI."
  }
}

run "portal_exists_without_monitoring" {
  command = plan

  variables {
    monitoring_enabled = false
  }

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org", grafana = "grafana.example.org", registry = "registry.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      jsonencode(keys(helm_release.oauth2_proxy)) == jsonencode(["kagent", "registry"]) &&
      jsonencode(keys(yamldecode(helm_release.portal[0].values[0]).uis)) == jsonencode(["kagent", "registry"])
    )
    error_message = "Without monitoring, only the kagent and registry UIs are published."
  }
}

# A plan does not show depends_on: the last assert reads it in portal.tf.
run "portal_release" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org", grafana = "grafana.example.org", registry = "registry.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      length(kubernetes_namespace_v1.portal) == 1 &&
      kubernetes_namespace_v1.portal[0].metadata[0].name == "portal" &&
      kubernetes_namespace_v1.portal[0].metadata[0].labels == tomap({ "agentic.io/public" = "true" })
    )
    error_message = "The portal namespace must be allowed to attach its routes to the public Gateway."
  }

  assert {
    condition = (
      helm_release.portal[0].name == "portal" &&
      helm_release.portal[0].namespace == "portal" &&
      helm_release.portal[0].repository == null &&
      endswith(helm_release.portal[0].chart, "/charts/portal") &&
      helm_release.portal[0].version == yamldecode(file("${helm_release.portal[0].chart}/Chart.yaml")).version &&
      helm_release.portal[0].wait == true &&
      helm_release.portal[0].atomic == true
    )
    error_message = "portal must install the local chart, at its version, in portal."
  }

  assert {
    condition = (
      jsonencode(yamldecode(helm_release.portal[0].values[0])) == jsonencode({
        keyVaultUrl         = "https://kv-agtevt.vault.azure.net/"
        tenantId            = "00000000-0000-0000-0000-000000000000"
        identityClientId    = "11111111-0000-0000-0000-000000000007"
        applicationClientId = "33333333-0000-0000-0000-000000000003"
        uis = {
          grafana = {
            host             = "grafana.example.org"
            cookieSecretName = "oauth2-cookie-grafana"
            listener         = "https-grafana"
            service          = "oauth2-proxy-grafana"
          }
          kagent = {
            host             = "kagent.example.org"
            cookieSecretName = "oauth2-cookie-kagent"
            listener         = "https-kagent"
            service          = "oauth2-proxy-kagent"
          }
          registry = {
            host             = "registry.example.org"
            cookieSecretName = "oauth2-cookie-registry"
            listener         = "https-registry"
            service          = "oauth2-proxy-registry"
            methods          = ["GET", "HEAD"]
          }
        }
      })
    )
    error_message = "The managed identity reads Key Vault, the portal application signs users in: the two IDs must not be swapped."
  }

  assert {
    condition = (
      length(helm_release.portal) == 1 &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"portal\" {", file("portal.tf"))[1])[0], "helm_release.external_secrets,") &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"portal\" {", file("portal.tf"))[1])[0], "helm_release.gateway,") &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"oauth2_proxy\" {", file("portal.tf"))[1])[0], "helm_release.portal,") &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"oauth2_proxy\" {", file("portal.tf"))[1])[0], "helm_release.kagent,") &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"oauth2_proxy\" {", file("portal.tf"))[1])[0], "helm_release.kps,")
    )
    error_message = "portal follows External Secrets and gateway; each oauth2-proxy follows portal, kagent and kps."
  }
  # Terraform orders whole resources: with that dependency, a registry that fails
  # to start would withhold every interface.
  assert {
    condition = (
      length(helm_release.portal) == 1 &&
      !strcontains(file("portal.tf"), "helm_release.agentregistry") &&
      !strcontains(file("portal.tf"), "helm_release.registry_")
    )
    error_message = "The kagent and Grafana UIs must not wait for the registry."
  }
}

run "oauth2_proxy_is_pinned" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      helm_release.oauth2_proxy["kagent"].name == "oauth2-proxy-kagent" &&
      helm_release.oauth2_proxy["kagent"].namespace == "portal" &&
      helm_release.oauth2_proxy["kagent"].repository == "https://oauth2-proxy.github.io/manifests" &&
      helm_release.oauth2_proxy["kagent"].chart == "oauth2-proxy" &&
      helm_release.oauth2_proxy["kagent"].version == "10.7.4" &&
      helm_release.oauth2_proxy["kagent"].wait == true &&
      helm_release.oauth2_proxy["kagent"].atomic == true
    )
    error_message = "oauth2-proxy must be chart 10.7.4. The chart names its Service after the release: the route expects oauth2-proxy-kagent."
  }
  # The chart sets the label app.kubernetes.io/instance to the release name.
  assert {
    condition = (
      helm_release.oauth2_proxy["kagent"].name == yamldecode(helm_release.kagent_bootstrap[0].values[0]).callers.proxyInstance &&
      helm_release.oauth2_proxy["kagent"].namespace == yamldecode(helm_release.kagent_bootstrap[0].values[0]).callers.portalNamespace
    )
    error_message = "The network policy of the kagent UI must let this very proxy in."
  }
}

run "oauth2_proxy_uses_federated_auth_and_no_secret" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["provider"] == "entra-id" &&
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["entra-id-federated-token-auth"] == true &&
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["oidc-issuer-url"] == "https://login.microsoftonline.com/00000000-0000-0000-0000-000000000000/v2.0" &&
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).podLabels == { "azure.workload.identity/use" = "true" }
    )
    error_message = "oauth2-proxy must sign in with the token the workload identity webhook projects."
  }

  assert {
    condition = (
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).serviceAccount == { enabled = false, name = "oauth2-proxy", automountServiceAccountToken = false } &&
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).config.existingSecret == "oauth2-proxy-kagent" &&
      jsonencode(yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).config.requiredSecretKeys) == jsonencode(["client-id", "cookie-secret"])
    )
    error_message = "The ServiceAccount and the Secret come from the portal chart, without a client secret or a token for the Kubernetes API."
  }

  assert {
    condition = (
      !strcontains(helm_release.oauth2_proxy["kagent"].values[0], "client-secret") &&
      !strcontains(helm_release.oauth2_proxy["kagent"].values[0], "clientSecret")
    )
    error_message = "No client secret anywhere in the values."
  }
}

run "oauth2_proxy_passes_the_id_token" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["pass-authorization-header"] == true &&
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["scope"] == "openid profile email" &&
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["api-route"] == "^/(api|a2a|mcp)"
    )
    error_message = "kagent reads the user from the ID token, and the UI expects 401 on its API, not a redirect."
  }

  assert {
    condition = (
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["upstream"] == "http://kagent-ui.kagent.svc.cluster.local:8080" &&
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["email-domain"] == "*" &&
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).config.forceLegacyConfig == false
    )
    error_message = "The flags are the only configuration: the chart must not write a file with its own upstreams."
  }

  assert {
    condition = (
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["reverse-proxy"] == true &&
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["trusted-proxy-ip"] == "10.244.0.0/16"
    )
    error_message = "Forwarded headers count only from pods, where the public gateway runs."
  }
}

run "cookie_lives_55_minutes" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["cookie-expire"] == "55m" &&
      !contains(keys(yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs), "cookie-refresh") &&
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["cookie-secure"] == true &&
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["cookie-samesite"] == "lax"
    )
    error_message = "The session must end before the ID token it carries, about an hour. There is no refresh token."
  }
}

run "oauth2_proxy_flags_are_the_expected_ones" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org", grafana = "grafana.example.org", registry = "registry.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  # The whole list, for every interface: skip-auth-regex, skip-auth-route, skip-jwt-bearer-tokens,
  # trusted-ip or skip-auth-strip-headers would let requests through, or their
  # headers, without a sign-in.
  assert {
    condition = jsonencode({
      for name, release in helm_release.oauth2_proxy : name => sort(keys(yamldecode(release.values[0]).extraArgs))
      }) == jsonencode({
      grafana = [
        "code-challenge-method",
        "cookie-expire",
        "cookie-samesite",
        "cookie-secure",
        "email-domain",
        "entra-id-federated-token-auth",
        "insecure-oidc-skip-nonce",
        "oidc-email-claim",
        "oidc-issuer-url",
        "provider",
        "redirect-url",
        "reverse-proxy",
        "scope",
        "skip-provider-button",
        "trusted-proxy-ip",
        "upstream",
      ]
      kagent = [
        "api-route",
        "code-challenge-method",
        "cookie-expire",
        "cookie-samesite",
        "cookie-secure",
        "email-domain",
        "entra-id-federated-token-auth",
        "insecure-oidc-skip-nonce",
        "oidc-email-claim",
        "oidc-issuer-url",
        "pass-authorization-header",
        "provider",
        "redirect-url",
        "reverse-proxy",
        "scope",
        "skip-provider-button",
        "trusted-proxy-ip",
        "upstream",
      ]
      registry = [
        "code-challenge-method",
        "cookie-expire",
        "cookie-samesite",
        "cookie-secure",
        "email-domain",
        "entra-id-federated-token-auth",
        "insecure-oidc-skip-nonce",
        "oidc-email-claim",
        "oidc-issuer-url",
        "provider",
        "redirect-url",
        "reverse-proxy",
        "scope",
        "skip-provider-button",
        "trusted-proxy-ip",
        "upstream",
      ]
    })
    error_message = "A flag was added or removed: check that nothing bypasses the sign-in, then update this list."
  }

  # The chart has other ways in: extraEnv, a configuration file, alphaConfig,
  # htpasswdFile. None of them may appear.
  assert {
    condition = alltrue([
      for release in values(helm_release.oauth2_proxy) :
      length(release.values) == 1 &&
      jsonencode(keys(yamldecode(release.values[0]))) == jsonencode(["config", "extraArgs", "podLabels", "resources", "serviceAccount"]) &&
      jsonencode(keys(yamldecode(release.values[0]).config)) == jsonencode(["existingSecret", "forceLegacyConfig", "requiredSecretKeys"])
    ])
    error_message = "The flags above must stay the only configuration of oauth2-proxy."
  }

  # oauth2-proxy skips this check by default.
  assert {
    condition = alltrue([
      for release in values(helm_release.oauth2_proxy) :
      try(yamldecode(release.values[0]).extraArgs["insecure-oidc-skip-nonce"], true) == false
    ])
    error_message = "The nonce of the ID token must be verified."
  }
}

# This release may already exist: moved keeps it, and the same values leave it
# untouched. Bytes, not a decoded copy: Helm compares the text.
run "kagent_proxy_keeps_its_address" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org", grafana = "grafana.example.org", registry = "registry.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      contains(keys(helm_release.oauth2_proxy), "kagent") &&
      strcontains(
        replace(file("portal.tf"), "/\\s+/", " "),
        "moved { from = helm_release.oauth2_proxy_kagent[0] to = helm_release.oauth2_proxy[\"kagent\"] }"
      )
    )
    error_message = "Without the moved block, Terraform would delete the proxy of kagent and create it again."
  }
  assert {
    condition = (
      length(helm_release.oauth2_proxy["kagent"].values) == 1 &&
      helm_release.oauth2_proxy["kagent"].timeout == 600 &&
      helm_release.oauth2_proxy["kagent"].values[0] == yamlencode({
        config = {
          existingSecret     = "oauth2-proxy-kagent"
          requiredSecretKeys = ["client-id", "cookie-secret"]
          forceLegacyConfig  = false
        }
        serviceAccount = { enabled = false, name = "oauth2-proxy", automountServiceAccountToken = false }
        podLabels      = { "azure.workload.identity/use" = "true" }
        extraArgs = {
          provider                        = "entra-id"
          "entra-id-federated-token-auth" = true
          "oidc-issuer-url"               = "https://login.microsoftonline.com/00000000-0000-0000-0000-000000000000/v2.0"
          "redirect-url"                  = "https://kagent.example.org/oauth2/callback"
          scope                           = "openid profile email"
          "code-challenge-method"         = "S256"
          "skip-provider-button"          = true
          "insecure-oidc-skip-nonce"      = false
          "email-domain"                  = "*"
          "oidc-email-claim"              = "preferred_username"
          upstream                        = "http://kagent-ui.kagent.svc.cluster.local:8080"
          "pass-authorization-header"     = true
          "api-route"                     = "^/(api|a2a|mcp)"
          "reverse-proxy"                 = true
          "trusted-proxy-ip"              = "10.244.0.0/16"
          "cookie-expire"                 = "55m"
          "cookie-secure"                 = true
          "cookie-samesite"               = "lax"
        }
        resources = { requests = { cpu = "10m", memory = "64Mi" } }
      })
    )
    error_message = "The values of the kagent proxy must not change with the number of interfaces."
  }
}

# Grafana reads the name in X-Forwarded-Preferred-Username, which oauth2-proxy
# sends by default. The ID token would be of no use to it.
run "grafana_proxy_sends_no_bearer" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org", grafana = "grafana.example.org", registry = "registry.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = alltrue([
      for flag in ["pass-authorization-header", "pass-access-token", "pass-user-headers", "pass-basic-auth"] :
      !contains(keys(yamldecode(helm_release.oauth2_proxy["grafana"].values[0]).extraArgs), flag)
    ])
    error_message = "Grafana must receive the name of the user and no token."
  }
  assert {
    condition = (
      yamldecode(helm_release.oauth2_proxy["grafana"].values[0]).extraArgs["upstream"] == "http://kps-grafana.monitoring.svc.cluster.local:80" &&
      yamldecode(helm_release.oauth2_proxy["grafana"].values[0]).extraArgs["redirect-url"] == "https://grafana.example.org/oauth2/callback" &&
      yamldecode(helm_release.oauth2_proxy["grafana"].values[0]).extraArgs["cookie-expire"] == "55m" &&
      yamldecode(helm_release.oauth2_proxy["grafana"].values[0]).config.existingSecret == "oauth2-proxy-grafana"
    )
    error_message = "The proxy of Grafana must use its own host and cookie secret."
  }
  # The chart sets the label app.kubernetes.io/instance to the release name.
  assert {
    condition = (
      helm_release.oauth2_proxy["grafana"].name == yamldecode(helm_release.monitoring_support[0].values[0]).callers.grafanaProxyInstance &&
      helm_release.oauth2_proxy["grafana"].namespace == yamldecode(helm_release.monitoring_support[0].values[0]).callers.portalNamespace
    )
    error_message = "The network policy of Grafana must let this very proxy in."
  }
}

run "redirect_url_is_the_kagent_host" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      yamldecode(helm_release.oauth2_proxy["kagent"].values[0]).extraArgs["redirect-url"] == "https://kagent.example.org/oauth2/callback"
    )
    error_message = "The redirect URL must be the one phase 1 registers on the portal application."
  }
}

# Phase 1 trusts the ServiceAccount monitoring/kps-grafana: the release name and
# the namespace are imposed.
run "kps_is_pinned_and_named" {
  command = plan

  assert {
    condition = (
      helm_release.kps[0].name == "kps" &&
      helm_release.kps[0].namespace == "monitoring" &&
      helm_release.kps[0].repository == "oci://ghcr.io/prometheus-community/charts" &&
      helm_release.kps[0].chart == "kube-prometheus-stack" &&
      helm_release.kps[0].version == "96.9.5" &&
      helm_release.kps[0].wait == true &&
      helm_release.kps[0].atomic == true &&
      helm_release.kps[0].timeout == 600
    )
    error_message = "kps must be kube-prometheus-stack 96.9.5 from ghcr.io, atomic, in monitoring."
  }
  # No label: this namespace must never attach a route to the public Gateway.
  assert {
    condition = (
      kubernetes_namespace_v1.monitoring[0].metadata[0].name == "monitoring" &&
      try(length(kubernetes_namespace_v1.monitoring[0].metadata[0].labels), 0) == 0
    )
    error_message = "The monitoring namespace must exist, closed to the public Gateway."
  }
  assert {
    condition = (
      helm_release.monitoring_support[0].name == "monitoring-support" &&
      helm_release.monitoring_support[0].namespace == "monitoring" &&
      helm_release.monitoring_support[0].repository == null &&
      endswith(helm_release.monitoring_support[0].chart, "/charts/monitoring-support") &&
      helm_release.monitoring_support[0].version == yamldecode(file("${helm_release.monitoring_support[0].chart}/Chart.yaml")).version &&
      helm_release.monitoring_support[0].wait == true &&
      helm_release.monitoring_support[0].atomic == true
    )
    error_message = "monitoring-support must install the local chart, at its version, in monitoring."
  }
  assert {
    condition = jsonencode(yamldecode(helm_release.monitoring_support[0].values[0])) == jsonencode({
      callers = {
        portalNamespace      = "portal"
        grafanaProxyInstance = "oauth2-proxy-grafana"
        prometheusName       = "kps-kube-prometheus-stack-prometheus"
        grafanaInstance      = "kps"
      }
    })
    error_message = "Only the oauth2-proxy of Grafana, in portal, and the Prometheus of kps may reach Grafana, and only the Grafana of kps may reach Prometheus."
  }
  # A selector that matches nothing would cut Grafana from Prometheus.
  assert {
    condition = (
      helm_release.kps[0].name == yamldecode(helm_release.monitoring_support[0].values[0]).callers.grafanaInstance &&
      "${helm_release.kps[0].name}-${helm_release.kps[0].chart}-prometheus" == yamldecode(helm_release.monitoring_support[0].values[0]).callers.prometheusName
    )
    error_message = "The policies must know Grafana and Prometheus by the names the release kps gives them."
  }
  assert {
    condition     = output.monitoring_enabled == true
    error_message = "The scripts read monitoring_enabled to know what to check."
  }
}

# The sidecar of Grafana finds the ConfigMaps by the label of the chart. The
# folder is read in the annotation that kps names.
run "dashboards_follow_kps" {
  command = plan

  assert {
    condition = (
      helm_release.dashboards[0].name == "dashboards" &&
      helm_release.dashboards[0].namespace == "monitoring" &&
      helm_release.dashboards[0].repository == null &&
      endswith(helm_release.dashboards[0].chart, "/charts/dashboards") &&
      helm_release.dashboards[0].version == yamldecode(file("${helm_release.dashboards[0].chart}/Chart.yaml")).version &&
      helm_release.dashboards[0].wait == true &&
      helm_release.dashboards[0].atomic == true
    )
    error_message = "dashboards must install the local chart, at its version, in monitoring."
  }
  assert {
    condition     = jsonencode(yamldecode(helm_release.dashboards[0].values[0])) == jsonencode({ folder = "Plateforme" })
    error_message = "The dashboards go in the Plateforme folder of Grafana."
  }
  # A plan does not show depends_on: read it in the body of the resource.
  assert {
    condition = (
      helm_release.dashboards[0].name == "dashboards" &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"dashboards\" {", file("monitoring.tf"))[1])[0], "depends_on = [helm_release.kps]")
    )
    error_message = "dashboards must be installed after kps."
  }
}

# A plan does not show depends_on: read it in the body of the resources.
run "kps_precedes_agentgateway" {
  command = plan

  assert {
    condition = (
      helm_release.kps[0].name == "kps" &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"agentgateway\" {", file("base.tf"))[1])[0], "helm_release.kps,") &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"agentgateway\" {", file("base.tf"))[1])[0], "helm_release.agentgateway_crds,")
    )
    error_message = "agentgateway must be installed after kps, which brings the PodMonitor and ServiceMonitor CRDs."
  }
  assert {
    condition = (
      helm_release.kps[0].name == "kps" &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"kps\" {", file("monitoring.tf"))[1])[0], "helm_release.monitoring_support,") &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"kps\" {", file("monitoring.tf"))[1])[0], "kubernetes_namespace_v1.monitoring,") &&
      alltrue([
        for dependency in ["helm_release.cert_manager,", "helm_release.external_secrets,", "kubernetes_namespace_v1.monitoring,"] :
        strcontains(split("\n}\n", split("resource \"helm_release\" \"monitoring_support\" {", file("monitoring.tf"))[1])[0], dependency)
      ])
    )
    error_message = "Order: cert-manager and External Secrets, monitoring-support (the network policy), then kps."
  }
}

run "aks_unreachable_exporters_are_off" {
  command = plan

  assert {
    condition = alltrue([
      for component in ["alertmanager", "kubeControllerManager", "kubeScheduler", "kubeEtcd", "kubeProxy"] :
      yamldecode(helm_release.kps[0].values[0])[component].enabled == false
    ])
    error_message = "AKS hides its control plane and Cilium replaces kube-proxy; no recipient is defined for alerts."
  }
  assert {
    condition     = yamldecode(helm_release.kps[0].values[0]).grafana.testFramework.enabled == false
    error_message = "The test pod of the Grafana chart must stay out of the release."
  }
  # Its image has no pinned version.
  assert {
    condition     = !can(yamldecode(helm_release.kps[0].values[0]).crds)
    error_message = "The CRD upgrade Job must stay off, its default."
  }
}

# Left alone, the chart selects only the monitors that carry its release label:
# that of agentgateway would be ignored without a word.
run "prometheus_selects_every_monitor" {
  command = plan

  assert {
    condition = jsonencode(yamldecode(helm_release.kps[0].values[0]).prometheus) == jsonencode({
      prometheusSpec = {
        podMonitorSelectorNilUsesHelmValues     = false
        serviceMonitorSelectorNilUsesHelmValues = false
        ruleSelectorNilUsesHelmValues           = false
        probeSelectorNilUsesHelmValues          = false
        scrapeConfigSelectorNilUsesHelmValues   = false

        retention = "15d"
        storageSpec = {
          volumeClaimTemplate = {
            spec = {
              accessModes = ["ReadWriteOnce"]
              resources   = { requests = { storage = "20Gi" } }
            }
          }
        }
        resources = {
          requests = { cpu = "200m", memory = "1Gi" }
          limits   = { memory = "2Gi" }
        }
      }
    })
    error_message = "Prometheus must read every monitor and keep 15 days on a 20 GiB volume."
  }
}

run "prometheus_storage_follows_the_variables" {
  command = plan

  variables {
    prometheus_retention_days = 90
    prometheus_storage_gb     = 200
  }

  assert {
    condition = (
      yamldecode(helm_release.kps[0].values[0]).prometheus.prometheusSpec.retention == "90d" &&
      yamldecode(helm_release.kps[0].values[0]).prometheus.prometheusSpec.storageSpec.volumeClaimTemplate.spec.resources.requests.storage == "200Gi"
    )
    error_message = "Retention and volume must follow their variables, up to their upper bounds."
  }
}

# The chart sets no request at all.
run "monitoring_pods_have_requests" {
  command = plan

  assert {
    condition = (
      jsonencode(yamldecode(helm_release.kps[0].values[0]).grafana.resources) == jsonencode({ requests = { cpu = "100m", memory = "256Mi" } }) &&
      jsonencode(yamldecode(helm_release.kps[0].values[0]).prometheusOperator.resources) == jsonencode({ requests = { cpu = "50m", memory = "128Mi" } }) &&
      jsonencode(yamldecode(helm_release.kps[0].values[0])["kube-state-metrics"].resources) == jsonencode({ requests = { cpu = "50m", memory = "128Mi" } }) &&
      jsonencode(yamldecode(helm_release.kps[0].values[0])["prometheus-node-exporter"].resources) == jsonencode({ requests = { cpu = "50m", memory = "64Mi" } })
    )
    error_message = "Every component must reserve its share of the system pool."
  }
  assert {
    condition = alltrue([
      for resources in [
        yamldecode(helm_release.kps[0].values[0]).grafana.sidecar.resources,
        yamldecode(helm_release.kps[0].values[0]).prometheusOperator.prometheusConfigReloader.resources,
        yamldecode(helm_release.kps[0].values[0]).prometheusOperator.admissionWebhooks.patch.resources,
      ] : length(resources.requests.cpu) > 0 && length(resources.requests.memory) > 0
    ])
    error_message = "The sidecars and the two webhook Jobs need requests too."
  }
}

# Without a public host there is no proxy in front of Grafana: auth.proxy would
# let anyone who reaches the port pick an identity.
run "grafana_proxy_auth_only_with_public_host" {
  command = plan

  assert {
    condition = (
      length(helm_release.kps[0].values) == 1 &&
      !can(yamldecode(helm_release.kps[0].values[0]).grafana["grafana.ini"]) &&
      !strcontains(helm_release.kps[0].values[0], "auth.proxy")
    )
    error_message = "Without a public host Grafana must keep its own sign-in."
  }
}

run "grafana_trusts_its_proxy_with_a_public_host" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", grafana = "grafana.example.org", registry = "registry.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      length(helm_release.kps[0].values) == 2 &&
      jsonencode(yamldecode(helm_release.kps[0].values[1])) == jsonencode({
        grafana = {
          "grafana.ini" = {
            server       = { root_url = "https://grafana.example.org" }
            auth         = { disable_login_form = true, disable_signout_menu = true }
            "auth.basic" = { enabled = false }
            "auth.proxy" = {
              enabled         = true
              header_name     = "X-Forwarded-Preferred-Username"
              header_property = "username"
              auto_sign_up    = true
            }
            security = { disable_initial_admin_creation = true }
            users    = { auto_assign_org_role = "Viewer" }
          }
        }
      })
    )
    error_message = "With a public host Grafana must take the user from its proxy, as Viewer, offer no other sign-in, and have no built-in admin that the header could claim."
  }
  assert {
    condition     = local.grafana_host == "grafana.example.org" && local.registry_host == "registry.example.org"
    error_message = "The hosts of Grafana and of the registry are those of phase 1."
  }
}

# The sidecars reload Grafana with its admin password, which auth.basic = false
# makes useless. The data sources are then read once, before Grafana starts: with
# the default watch method that init container would never end.
run "grafana_sidecars_do_not_need_basic_auth" {
  command = plan

  assert {
    condition = (
      jsonencode(yamldecode(helm_release.kps[0].values[0]).grafana.sidecar.datasources) == jsonencode({
        skipReload      = true
        initDatasources = true
        watchMethod     = "LIST"
        alertmanager    = { enabled = false }
      }) &&
      jsonencode(yamldecode(helm_release.kps[0].values[0]).grafana.sidecar.dashboards) == jsonencode({
        skipReload       = true
        folderAnnotation = "grafana_folder"
        provider         = { foldersFromFilesStructure = true }
      })
    )
    error_message = "The sidecars must not call the Grafana API, the data sources must be listed once at start, and none may point to Alertmanager, which is off."
  }
}

# With a public host too: the switch wins over it.
run "nothing_from_monitoring_when_disabled" {
  command = plan

  variables {
    monitoring_enabled = false
  }

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", grafana = "grafana.example.org", registry = "registry.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      length(kubernetes_namespace_v1.monitoring) == 0 &&
      length(helm_release.monitoring_support) == 0 &&
      length(helm_release.kps) == 0 &&
      length(helm_release.dashboards) == 0
    )
    error_message = "With monitoring_enabled = false nothing of monitoring.tf may exist."
  }
  assert {
    condition = (
      length(helm_release.agentgateway.values) == 1 &&
      helm_release.agentgateway.values[0] == yamlencode({ monitoring = { enabled = false } })
    )
    error_message = "Without the CRDs of kps, agentgateway must not render its monitors."
  }
  assert {
    condition     = output.monitoring_enabled == false
    error_message = "The scripts must know that there is nothing to check."
  }
}

run "monitoring_limits_are_bounded" {
  command = plan

  variables {
    prometheus_retention_days = 0
    prometheus_storage_gb     = 4
  }

  expect_failures = [var.prometheus_retention_days, var.prometheus_storage_gb]
}

run "monitoring_limits_are_bounded_on_the_other_side" {
  command = plan

  variables {
    prometheus_retention_days = 91
    prometheus_storage_gb     = 201
  }

  expect_failures = [var.prometheus_retention_days, var.prometheus_storage_gb]
}

run "monitoring_limits_are_integers" {
  command = plan

  variables {
    prometheus_retention_days = 1.5
    prometheus_storage_gb     = 20.5
  }

  expect_failures = [var.prometheus_retention_days, var.prometheus_storage_gb]
}

# Without a public host too: the registry is then reached with a port-forward.
run "registry_is_pinned" {
  command = plan

  assert {
    condition = (
      length(kubernetes_namespace_v1.registry) == 1 &&
      kubernetes_namespace_v1.registry[0].metadata[0].name == "agentregistry" &&
      try(length(kubernetes_namespace_v1.registry[0].metadata[0].labels), 0) == 0
    )
    error_message = "The namespace of the registry must not be open to the public Gateway: its API signs nobody in."
  }
  assert {
    condition = (
      helm_release.registry_support[0].name == "registry-support" &&
      helm_release.registry_support[0].namespace == "agentregistry" &&
      helm_release.registry_support[0].repository == null &&
      endswith(helm_release.registry_support[0].chart, "/charts/registry-support") &&
      helm_release.registry_support[0].version == yamldecode(file("${helm_release.registry_support[0].chart}/Chart.yaml")).version &&
      helm_release.registry_support[0].wait_for_jobs == true &&
      helm_release.registry_support[0].timeout == 600
    )
    error_message = "registry-support must install the local chart, at its version, and wait for the SQL Job."
  }
  assert {
    condition = (
      helm_release.agentregistry[0].name == "agentregistry" &&
      helm_release.agentregistry[0].namespace == "agentregistry" &&
      helm_release.agentregistry[0].repository == "oci://ghcr.io/agentregistry-dev/agentregistry/charts" &&
      helm_release.agentregistry[0].chart == "agentregistry" &&
      helm_release.agentregistry[0].version == "0.5.0"
    )
    error_message = "agentregistry must be 0.5.0 from ghcr.io, under the name its Service and its pods take."
  }
  assert {
    condition = (
      helm_release.registry_catalog[0].name == "registry-catalog" &&
      helm_release.registry_catalog[0].namespace == "agentregistry" &&
      helm_release.registry_catalog[0].repository == null &&
      endswith(helm_release.registry_catalog[0].chart, "/charts/registry-catalog") &&
      helm_release.registry_catalog[0].version == yamldecode(file("${helm_release.registry_catalog[0].chart}/Chart.yaml")).version &&
      helm_release.registry_catalog[0].wait_for_jobs == true &&
      helm_release.registry_catalog[0].timeout == 600
    )
    error_message = "registry-catalog must install the local chart, at its version, and wait for its Job."
  }
  assert {
    condition = alltrue([
      for r in [helm_release.registry_support[0], helm_release.agentregistry[0], helm_release.registry_catalog[0]] :
      r.wait == true && r.atomic == true
    ])
    error_message = "Every release of the registry waits and rolls back on failure."
  }
  assert {
    condition = jsonencode(yamldecode(helm_release.registry_support[0].values[0])) == jsonencode({
      keyVaultUrl = "https://kv-agtevt.vault.azure.net/"
      tenantId    = "00000000-0000-0000-0000-000000000000"
      clientIds = {
        agentregistry = "11111111-0000-0000-0000-000000000008"
        dbPrep        = "11111111-0000-0000-0000-000000000006"
      }
      postgres = {
        host      = "pg-agtevt.postgres.database.azure.com"
        adminUser = "id-agtevt-db-prep"
      }
      callers = {
        portalNamespace = "portal"
        proxyInstance   = "oauth2-proxy-registry"
        catalogInstance = "registry-catalog"
      }
    })
    error_message = "registry-support must get the vault, the two identities, the server and the only callers of the registry."
  }
  # A plan does not show depends_on: read it in the body of the resources.
  assert {
    condition = (
      length(helm_release.registry_support) == 1 &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"registry_support\" {", file("registry.tf"))[1])[0], "helm_release.external_secrets,") &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"registry_support\" {", file("registry.tf"))[1])[0], "kubernetes_namespace_v1.registry,") &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"agentregistry\" {", file("registry.tf"))[1])[0], "depends_on = [helm_release.registry_support]") &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"registry_catalog\" {", file("registry.tf"))[1])[0], "helm_release.agentregistry,") &&
      strcontains(split("\n}\n", split("resource \"helm_release\" \"registry_catalog\" {", file("registry.tf"))[1])[0], "helm_release.agents,")
    )
    error_message = "Order: External Secrets, registry-support (role, Secret, network policy), agentregistry, then registry-catalog, after the agents too."
  }
}

# The default of the chart is a cluster role that writes every Secret, behind an
# API that asks nobody for a token.
run "registry_has_no_cluster_rights" {
  command = plan

  assert {
    condition = (
      length(helm_release.agentregistry[0].values) == 1 &&
      jsonencode(yamldecode(helm_release.agentregistry[0].values[0])) == jsonencode({
        image  = { digest = "sha256:b27f0b8ebd2f79bacd93ff994962369a8b66adc22932d14e960a0a45c530ea72" }
        config = { agentRegistryMcpPort = "0" }
        database = {
          postgres = {
            type = "external"
            external = {
              secretRef = { name = "agentregistry-database", key = "AGENT_REGISTRY_DATABASE_URL" }
            }
          }
        }
        rbac = { enabled = false }
      })
    )
    error_message = "agentregistry must have no Kubernetes right, no MCP listener, a pinned image, and the database of registry-support."
  }
}

run "registry_route_is_read_only" {
  command = plan

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org", grafana = "grafana.example.org", registry = "registry.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition     = jsonencode(yamldecode(helm_release.portal[0].values[0]).uis.registry.methods) == jsonencode(["GET", "HEAD"])
    error_message = "Any signed-in user could write to the registry: its public route must let only GET and HEAD through."
  }
  assert {
    condition = (
      !can(yamldecode(helm_release.portal[0].values[0]).uis.kagent.methods) &&
      !can(yamldecode(helm_release.portal[0].values[0]).uis.grafana.methods)
    )
    error_message = "The other interfaces need every method."
  }
  assert {
    condition = (
      yamldecode(helm_release.oauth2_proxy["registry"].values[0]).extraArgs["upstream"] == "http://agentregistry.agentregistry.svc.cluster.local:12121" &&
      yamldecode(helm_release.oauth2_proxy["registry"].values[0]).extraArgs["redirect-url"] == "https://registry.example.org/oauth2/callback" &&
      yamldecode(helm_release.oauth2_proxy["registry"].values[0]).config.existingSecret == "oauth2-proxy-registry"
    )
    error_message = "The proxy of the registry must use its own host and cookie secret."
  }
  # The chart sets the label app.kubernetes.io/instance to the release name.
  assert {
    condition = (
      helm_release.oauth2_proxy["registry"].name == yamldecode(helm_release.registry_support[0].values[0]).callers.proxyInstance &&
      helm_release.oauth2_proxy["registry"].namespace == yamldecode(helm_release.registry_support[0].values[0]).callers.portalNamespace &&
      helm_release.registry_catalog[0].name == yamldecode(helm_release.registry_support[0].values[0]).callers.catalogInstance
    )
    error_message = "The network policy of the registry must let this very proxy and the catalogue Job in."
  }
  assert {
    condition     = output.registry_host == "registry.example.org" && output.grafana_host == "grafana.example.org"
    error_message = "Test-Platform.ps1 must know the public hosts of the registry and of Grafana."
  }
}

run "catalog_lists_every_agent" {
  command = plan

  variables {
    agents = {
      second = { description = "Deuxième agent.", system_prompt = "x" }
      first  = { description = "Premier agent.", system_prompt = "x" }
    }
  }

  assert {
    condition = jsonencode(yamldecode(helm_release.registry_catalog[0].values[0])) == jsonencode({
      registryUrl = "http://agentregistry.agentregistry.svc.cluster.local:12121"
      mcpUrl      = "http://ai-gateway.agentgateway-system.svc.cluster.local/mcp"
      agents = [
        { name = "first", description = "Premier agent." },
        { name = "second", description = "Deuxième agent." },
      ]
    })
    error_message = "The catalogue must list every agent, with its description only: system prompts stay out."
  }
  assert {
    condition = (
      yamldecode(helm_release.registry_catalog[0].values[0]).mcpUrl ==
      yamldecode(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent).mcpServers.kagent.url
    )
    error_message = "The catalogue must give the MCP address that LibreChat uses."
  }
}

run "no_catalog_without_kagent" {
  command = plan

  variables {
    kagent_enabled = false
  }

  assert {
    condition = (
      length(helm_release.registry_catalog) == 0 &&
      length(helm_release.registry_support) == 1 &&
      length(helm_release.agentregistry) == 1
    )
    error_message = "Without agents there is nothing to list, but the registry stays."
  }
}

# With a public host too: the switch wins over it.
run "nothing_from_registry_when_disabled" {
  command = plan

  variables {
    registry_enabled = false
  }

  override_data {
    target          = data.terraform_remote_state.azure
    override_during = plan
    values = {
      outputs = {
        tenant_id            = "00000000-0000-0000-0000-000000000000"
        resource_group_name  = "rg-agtevt"
        cluster_name         = "aks-agtevt"
        gateway_api_audience = "33333333-0000-0000-0000-000000000001"
        gateway_scope        = "api://33333333-0000-0000-0000-000000000001/agents.invoke"
        librechat_client_id  = "33333333-0000-0000-0000-000000000002"
        portal_client_id     = "33333333-0000-0000-0000-000000000003"
        public_hosts         = { chat = "agents.example.org", kagent = "kagent.example.org", grafana = "grafana.example.org", registry = "registry.example.org" }
        public_ip_name       = "pip-agtevt"
        acme_email           = "acme@example.org"
        key_vault_uri        = "https://kv-agtevt.vault.azure.net/"
        models               = { gpt-light = { deployment = "gpt-light" }, gpt-medium = { deployment = "gpt-medium" } }
        foundry_account_name = "aif-agtevt"
        foundry_project_name = "proj-agtevt"
        workload_identities = {
          gateway        = { client_id = "11111111-0000-0000-0000-000000000001" }
          gateway-public = { client_id = "11111111-0000-0000-0000-000000000002" }
          librechat      = { client_id = "11111111-0000-0000-0000-000000000003" }
          kagent         = { client_id = "11111111-0000-0000-0000-000000000004", name = "id-agtevt-kagent" }
          substrate      = { client_id = "11111111-0000-0000-0000-000000000005", name = "id-agtevt-substrate" }
          db-prep        = { client_id = "11111111-0000-0000-0000-000000000006", name = "id-agtevt-db-prep" }
          agentregistry  = { client_id = "11111111-0000-0000-0000-000000000008" }
          portal         = { client_id = "11111111-0000-0000-0000-000000000007" }
        }
        postgres_fqdn = "pg-agtevt.postgres.database.azure.com"
      }
    }
  }

  assert {
    condition = (
      length(kubernetes_namespace_v1.registry) == 0 &&
      length(helm_release.registry_support) == 0 &&
      length(helm_release.agentregistry) == 0 &&
      length(helm_release.registry_catalog) == 0
    )
    error_message = "With registry_enabled = false nothing of registry.tf may exist."
  }
  assert {
    condition = (
      !can(yamldecode(helm_release.gateway.values[0]).public.registryHost) &&
      jsonencode(keys(helm_release.oauth2_proxy)) == jsonencode(["grafana", "kagent"]) &&
      jsonencode(keys(yamldecode(helm_release.portal[0].values[0]).uis)) == jsonencode(["grafana", "kagent"])
    )
    error_message = "With registry_enabled = false nothing may be published for the registry."
  }
  assert {
    condition     = output.registry_host == null && output.grafana_host == "grafana.example.org"
    error_message = "A registry that is not installed has no public host to check."
  }
}

# -----------------------------------------------------------------------------
# Local model
# -----------------------------------------------------------------------------

# The variables above are pinned: the declaration itself is read here.
run "kaito_model_default" {
  command = plan

  assert {
    condition = strcontains(
      replace(split("\n}\n", split("variable \"kaito_model\" {", file("variables.tf"))[1])[0], "/ +/", " "),
      join("\n", [
        " default = {",
        " name = \"${var.kaito_model.name}\"",
        " preset = \"${var.kaito_model.preset}\"",
        " served_model = \"${var.kaito_model.served_model}\"",
        " max_model_len = null",
        " }",
      ]),
    )
    error_message = "The default of kaito_model must be the one pinned in the variables of this file."
  }
  assert {
    condition     = var.gpu_enabled == false && var.gpu_instance_type == "Standard_NV36ads_A10_v5"
    error_message = "The GPU must be off by default, and an A10 when it is on."
  }
}

# The same names in both runs: turning the GPU on or off must not restart
# LibreChat, nor break an agent that uses the local model.
run "local_model_is_published_gpu_on_or_off" {
  command = plan

  variables {
    gpu_enabled = false
    agents      = { a = { description = "d", system_prompt = "p", model_alias = "Phi-4-mini" } }
  }

  assert {
    condition = jsonencode(output.published_models) == jsonencode([
      "gpt-high-foundry", "gpt-medium-foundry", "gpt-light-foundry", "Phi-4-mini-local-gpu",
    ])
    error_message = "The local model must stay published while the GPU is off."
  }
  assert {
    condition     = output.local_model_published_name == "Phi-4-mini-local-gpu" && output.gpu_enabled == false
    error_message = "The scripts must know the published name and that the GPU is off."
  }
  assert {
    condition     = yamldecode(helm_release.agents[0].values[0]).agents[0].model == "Phi-4-mini-local-gpu"
    error_message = "An agent must be able to use the local model by its name."
  }
  assert {
    condition = jsonencode([
      for m in yamldecode(helm_release.gateway.values[0]).metrics.models : m if m.family == "local-gpu"
    ]) == jsonencode([{ name = "Phi-4-mini-local-gpu", family = "local-gpu" }])
    error_message = "The metrics must know the local model while the GPU is off."
  }
  assert {
    condition     = output.scaleway_published_name == null && output.registry_host == null && output.grafana_host == null
    error_message = "Without scaleway_model or public_hosts there is nothing more to check."
  }
}

run "local_model_is_published_with_the_gpu_on" {
  command = plan

  variables {
    gpu_enabled = true
    agents      = { a = { description = "d", system_prompt = "p", model_alias = "Phi-4-mini" } }
  }

  assert {
    condition = (
      jsonencode(output.published_models) == jsonencode(run.local_model_is_published_gpu_on_or_off.published_models) &&
      output.local_model_published_name == run.local_model_is_published_gpu_on_or_off.local_model_published_name
    )
    error_message = "Turning the GPU on must not change the published models."
  }
  assert {
    condition = (
      jsonencode(yamldecode(yamldecode(helm_release.librechat.values[0]).librechat.configYamlContent).endpoints.custom[0].models.default) ==
      jsonencode(run.local_model_is_published_gpu_on_or_off.published_models)
    )
    error_message = "LibreChat must list the same models: another list restarts it."
  }
  assert {
    condition = jsonencode([
      for m in yamldecode(helm_release.gateway.values[0]).metrics.models : m if m.family == "local-gpu"
    ]) == jsonencode([{ name = "Phi-4-mini-local-gpu", family = "local-gpu" }])
    error_message = "The metrics must know the local model while the GPU is on."
  }
}

run "stopped_message_only_when_gpu_off" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.models.values[0]).local.stopped == true
    error_message = "While the GPU is off the gateway must answer in place of the local model."
  }
}

run "no_stopped_message_when_gpu_on" {
  command = plan

  variables {
    gpu_enabled = true
  }

  assert {
    condition = jsonencode(yamldecode(helm_release.models.values[0]).local) == jsonencode({
      enabled       = true
      name          = "phi-4-mini-local-gpu"
      publishedName = "Phi-4-mini-local-gpu"
      baseUrl       = "http://phi-4-mini.local-model.svc.cluster.local/v1"
      servedModel   = "phi-4-mini-instruct"
      stopped       = false
    })
    error_message = "While the GPU is on the calls must reach the Service of the Workspace."
  }
}

run "no_workspace_when_gpu_off" {
  command = plan

  assert {
    condition     = length(helm_release.local_model) == 0
    error_message = "While the GPU is off there must be no Workspace, hence no paid node."
  }
  # Outside the release: the finalizer of KAITO still runs when it goes away.
  assert {
    condition = (
      length(kubernetes_namespace_v1.local_model) == 1 &&
      kubernetes_namespace_v1.local_model[0].metadata[0].name == "local-model" &&
      kubernetes_namespace_v1.local_model[0].metadata[0].labels == null
    )
    error_message = "The namespace must exist whatever the GPU does, closed to the public Gateway."
  }
}

run "workspace_only_when_gpu_on" {
  command = plan

  variables {
    gpu_enabled = true
  }

  assert {
    condition = (
      length(helm_release.local_model) == 1 &&
      helm_release.local_model[0].name == "local-model" &&
      helm_release.local_model[0].namespace == "local-model" &&
      helm_release.local_model[0].repository == null &&
      endswith(helm_release.local_model[0].chart, "/charts/local-model") &&
      helm_release.local_model[0].version == yamldecode(file("${helm_release.local_model[0].chart}/Chart.yaml")).version &&
      helm_release.local_model[0].wait == true &&
      helm_release.local_model[0].atomic == true &&
      helm_release.local_model[0].timeout == 300
    )
    error_message = "local-model must install the local chart, at its version, in its namespace."
  }
  assert {
    condition = jsonencode(yamldecode(helm_release.local_model[0].values[0])) == jsonencode({
      workspace = {
        name         = "phi-4-mini"
        instanceType = "Standard_NV36ads_A10_v5"
        preset       = "phi-4-mini-instruct"
      }
      callers = {
        gatewayNamespace = "agentgateway-system"
        gatewayName      = "ai-gateway"
      }
      monitoring = {
        enabled        = true
        namespace      = "monitoring"
        prometheusName = "kps-kube-prometheus-stack-prometheus"
      }
    })
    error_message = "The chart must get the Workspace, the gateway that calls it and the monitoring."
  }
  assert {
    condition = (
      output.gpu_enabled == true &&
      output.kaito_workspace == "phi-4-mini" &&
      output.local_model_namespace == "local-model"
    )
    error_message = "The scripts must know where the Workspace is."
  }
  # A plan does not show depends_on. After models: its message must go first.
  # After kps: the PodMonitor needs its CRD.
  assert {
    condition = alltrue([
      for dependency in ["helm_release.models,", "helm_release.kps,", "kubernetes_namespace_v1.local_model,"] :
      strcontains(split("\n}\n", split("resource \"helm_release\" \"${replace(helm_release.local_model[0].name, "-", "_")}\" {", file("local-model.tf"))[1])[0], dependency)
    ])
    error_message = "local-model must come after models, the monitoring and its namespace."
  }
}

run "local_model_follows_its_variables" {
  command = plan

  variables {
    gpu_enabled        = true
    gpu_instance_type  = "Standard_NC24ads_A100_v4"
    kaito_model        = { name = "Qwen2.5-Coder", preset = "qwen2.5-coder-7b-instruct", served_model = "qwen2.5", max_model_len = 32768 }
    monitoring_enabled = false
  }

  assert {
    condition = jsonencode(yamldecode(helm_release.local_model[0].values[0])) == jsonencode({
      workspace = {
        name         = "qwen2-5-coder"
        instanceType = "Standard_NC24ads_A100_v4"
        preset       = "qwen2.5-coder-7b-instruct"
        maxModelLen  = 32768
      }
      callers = {
        gatewayNamespace = "agentgateway-system"
        gatewayName      = "ai-gateway"
      }
      monitoring = {
        enabled        = false
        namespace      = "monitoring"
        prometheusName = "kps-kube-prometheus-stack-prometheus"
      }
    })
    error_message = "The Workspace must follow the variables, under a DNS label."
  }
  # The Service has the name of the Workspace.
  assert {
    condition = (
      yamldecode(helm_release.models.values[0]).local.baseUrl == "http://qwen2-5-coder.local-model.svc.cluster.local/v1" &&
      yamldecode(helm_release.models.values[0]).local.servedModel == "qwen2.5" &&
      output.kaito_workspace == "qwen2-5-coder" &&
      output.local_model_published_name == "Qwen2.5-Coder-local-gpu"
    )
    error_message = "The gateway must call the Service of that Workspace."
  }
}

run "kaito_and_manual_local_model_are_exclusive" {
  command = plan

  variables {
    local_model = { name = "qwen", base_url = "http://workspace.kaito.svc.cluster.local/v1", served_model = "qwen" }
  }

  expect_failures = [var.local_model]
}

run "gpu_needs_a_kaito_model" {
  command = plan

  variables {
    gpu_enabled = true
    kaito_model = null
  }

  expect_failures = [var.gpu_enabled]
}

# The message is the only way out of a loop: with the GPU on, deploy-platform.ps1
# fails here and gpu-stop.ps1 refuses to destroy the namespace. A test cannot read
# the message of a validation: read it in the file.
run "gpu_without_a_kaito_model_names_the_way_out" {
  command = plan

  assert {
    condition = (
      var.gpu_enabled == false &&
      can(regex(
        "error_message = \"[^\n]*kaito_model back[^\n]*gpu-stop\\.ps1[^\n]*kaito_model = null[^\n]*\"",
        split("\nvariable ", split("variable \"gpu_enabled\" {", file("variables.tf"))[1])[0],
      ))
    )
    error_message = "The validation of gpu_enabled must say, in order: put kaito_model back, run gpu-stop.ps1, then set it to null."
  }
}

run "gpu_instance_type_is_a_gpu_size" {
  command = plan

  variables {
    gpu_instance_type = "Standard_D4as_v5"
  }

  expect_failures = [var.gpu_instance_type]
}

run "kaito_model_name_must_fit_a_service" {
  command = plan

  variables {
    kaito_model = { name = "4-mini", preset = "phi-4-mini-instruct", served_model = "phi-4-mini-instruct" }
  }

  expect_failures = [var.kaito_model]
}

run "kaito_model_must_be_complete" {
  command = plan

  variables {
    kaito_model = { name = "Phi-4-mini", preset = "phi-4-mini-instruct", served_model = "" }
  }

  expect_failures = [var.kaito_model]
}

run "kaito_model_context_is_an_integer" {
  command = plan

  variables {
    kaito_model = { name = "Phi-4-mini", preset = "phi-4-mini-instruct", served_model = "phi-4-mini-instruct", max_model_len = 1.5 }
  }

  expect_failures = [var.kaito_model]
}

run "kaito_model_context_is_positive" {
  command = plan

  variables {
    kaito_model = { name = "Phi-4-mini", preset = "phi-4-mini-instruct", served_model = "phi-4-mini-instruct", max_model_len = 0 }
  }

  expect_failures = [var.kaito_model]
}

run "nothing_local_without_kaito_model" {
  command = plan

  variables {
    kaito_model = null
  }

  assert {
    condition     = length(kubernetes_namespace_v1.local_model) == 0 && length(helm_release.local_model) == 0
    error_message = "With kaito_model = null nothing of local-model.tf may exist."
  }
  assert {
    condition     = jsonencode(yamldecode(helm_release.models.values[0]).local) == jsonencode({ enabled = false })
    error_message = "With kaito_model = null the models chart must get what it did before."
  }
  assert {
    condition     = jsonencode(output.published_models) == jsonencode(["gpt-high-foundry", "gpt-medium-foundry", "gpt-light-foundry"])
    error_message = "With kaito_model = null only the Foundry models are published."
  }
  assert {
    condition     = jsonencode([for m in yamldecode(helm_release.gateway.values[0]).metrics.models : m.name]) == jsonencode(output.published_models)
    error_message = "With kaito_model = null the metrics must not know a local model."
  }
  assert {
    condition = (
      output.gpu_enabled == false &&
      output.kaito_workspace == null &&
      output.local_model_namespace == null &&
      output.local_model_published_name == null
    )
    error_message = "The scripts must see that there is no local model to start or stop."
  }
}
