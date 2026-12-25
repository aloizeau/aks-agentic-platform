# The models the gateway publishes. Names are computed here, so that the chart
# and published_models cannot disagree. Callers know a model by its alias and
# where it runs, not by the deployment behind it.
locals {
  ranked_aliases = ["gpt-high", "gpt-medium", "gpt-light"]
  foundry_aliases = concat(
    [for alias in local.ranked_aliases : alias if contains(keys(local.azure.models), alias)],
    sort(setsubtract(keys(local.azure.models), local.ranked_aliases)),
  )

  # Object names are DNS-1123: they are not shown to callers.
  foundry_models = [
    for alias in local.foundry_aliases : {
      name          = trim(replace(lower("${alias}-foundry"), "/[^a-z0-9]+/", "-"), "-")
      publishedName = format(var.model_label_format, alias, "foundry")
      deployment    = local.azure.models[alias].deployment
    }
  ]

  # The model of KAITO, whether its GPU is on or off, else the one of local_model.
  # The variables do not accept both.
  local_model = var.kaito_model == null ? var.local_model : {
    name         = var.kaito_model.name
    base_url     = local.kaito_base_url
    served_model = var.kaito_model.served_model
  }

  # A list of zero or one model: null when there is none.
  local_models = [
    for m in [local.local_model] : {
      name          = trim(replace(lower("${m.name}-local-gpu"), "/[^a-z0-9]+/", "-"), "-")
      publishedName = format(var.model_label_format, m.name, "local-gpu")
      baseUrl       = m.base_url
      servedModel   = m.served_model
    } if m != null
  ]

  # The API key is not here: External Secrets reads it from Key Vault.
  scaleway_models = [
    for m in [var.scaleway_model] : {
      name          = trim(replace(lower("${m.name}-scaleway"), "/[^a-z0-9]+/", "-"), "-")
      publishedName = format(var.model_label_format, m.name, "scaleway")
      baseUrl       = m.base_url
      servedModel   = m.served_model
      keyVaultUrl   = local.azure.key_vault_uri
      tenantId      = local.azure.tenant_id
    } if m != null
  ]

  # The metrics of the gateway label both.
  published_model_families = concat(
    [for model in local.foundry_models : { name = model.publishedName, family = "foundry" }],
    [for model in local.local_models : { name = model.publishedName, family = "local-gpu" }],
    [for model in local.scaleway_models : { name = model.publishedName, family = "scaleway" }],
  )

  published_models = [for model in local.published_model_families : model.name]

  # What an agent names in model_alias: a Foundry alias, or the name of the local
  # or Scaleway model. A Foundry alias wins over the same name elsewhere.
  published_name_by_alias = merge(
    { for m in [var.scaleway_model] : m.name => local.scaleway_models[0].publishedName if m != null },
    { for m in [local.local_model] : m.name => local.local_models[0].publishedName if m != null },
    { for i, alias in local.foundry_aliases : alias => local.foundry_models[i].publishedName },
  )
}

resource "helm_release" "models" {
  name      = "models"
  namespace = local.gateway_namespace
  chart     = "${path.module}/../../charts/models"
  version   = "0.2.0"

  values = [yamlencode({
    foundry = {
      resourceName = local.azure.foundry_account_name
      projectName  = local.azure.foundry_project_name
      models       = local.foundry_models
    }
    local = merge(
      { enabled = length(local.local_models) > 0 },
      # GPU off: the gateway answers in place of the model.
      { for name, value in { stopped = !var.gpu_enabled } : name => value if var.kaito_model != null },
      local.local_models...
    )
    scaleway = merge({ enabled = length(local.scaleway_models) > 0 }, local.scaleway_models...)
  })]

  wait   = true
  atomic = true

  # The models route comes with the gateway, the SecretStore CRDs with External
  # Secrets.
  depends_on = [helm_release.gateway, helm_release.external_secrets]
}
