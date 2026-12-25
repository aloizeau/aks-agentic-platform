# The model KAITO, an AKS add-on, serves on a GPU node. Its release exists only
# while the GPU is on; the model stays published all the time (models.tf).
resource "kubernetes_namespace_v1" "local_model" {
  count = var.kaito_model == null ? 0 : 1

  # Outside the release: KAITO still has work to do in it after the release is
  # gone. Without the agentic.io/public label: no route may attach to the public
  # Gateway from here.
  metadata {
    name = local.local_model_namespace
  }
}

# Creating it creates a paid node; destroying it asks KAITO to delete the node.
resource "helm_release" "local_model" {
  count = var.gpu_enabled ? 1 : 0

  name      = "local-model"
  namespace = local.local_model_namespace
  chart     = "${path.module}/../../charts/local-model"
  version   = "0.1.1"

  values = [yamlencode({
    workspace = merge(
      {
        name         = local.kaito_workspace
        instanceType = var.gpu_instance_type
        preset       = try(var.kaito_model.preset, null)
      },
      { for name, value in { maxModelLen = try(var.kaito_model.max_model_len, null) } : name => value if value != null },
    )
    callers = {
      gatewayNamespace = local.gateway_namespace
      gatewayName      = local.gateway_name
    }
    monitoring = {
      enabled        = var.monitoring_enabled
      namespace      = local.monitoring_namespace
      prometheusName = local.prometheus_name
    }
  })]

  # Helm knows nothing about a Workspace: it returns once the objects exist, while
  # the node and the model still need tens of minutes. On destroy it waits until
  # the Workspace is gone, not the node. Five minutes cover both.
  wait    = true
  atomic  = true
  timeout = 300

  # models first: it withdraws the "stopped" answer. kps brings the CRD of the
  # PodMonitor.
  depends_on = [
    helm_release.models,
    helm_release.kps,
    kubernetes_namespace_v1.local_model,
  ]
}
