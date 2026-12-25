# Prometheus and Grafana (kube-prometheus-stack). Before agentgateway, whose
# monitors need the CRDs of this chart. Helm installs those CRDs once and never
# updates them: a new chart version may need them applied by hand.
resource "kubernetes_namespace_v1" "monitoring" {
  count = var.monitoring_enabled ? 1 : 0

  # Without the agentic.io/public label: no route may attach to the public
  # Gateway from here. Destroying it also deletes the volume of Prometheus.
  metadata {
    name = local.monitoring_namespace
  }
}

# The network policies of Grafana and Prometheus. That of Grafana must exist before
# Grafana starts.
resource "helm_release" "monitoring_support" {
  count = var.monitoring_enabled ? 1 : 0

  name      = "monitoring-support"
  namespace = local.monitoring_namespace
  chart     = "${path.module}/../../charts/monitoring-support"
  version   = "0.3.0"

  values = [yamlencode({
    callers = {
      portalNamespace      = local.portal_namespace
      grafanaProxyInstance = local.grafana_proxy_instance
      prometheusName       = local.prometheus_name
      # The release below.
      grafanaInstance = "kps"
    }
  })]

  wait   = true
  atomic = true

  depends_on = [
    helm_release.cert_manager,
    helm_release.external_secrets,
    kubernetes_namespace_v1.monitoring,
  ]
}

resource "helm_release" "kps" {
  count = var.monitoring_enabled ? 1 : 0

  # Imposed by phase 1: the federated identity of Grafana trusts the
  # ServiceAccount kps-grafana, named after the release.
  name       = "kps"
  namespace  = local.monitoring_namespace
  repository = "oci://ghcr.io/prometheus-community/charts"
  chart      = "kube-prometheus-stack"
  version    = "96.9.5"

  # The chart sets no resource request: those below are estimates.
  values = concat(
    [yamlencode({
      # No recipient is defined for alerts.
      alertmanager = { enabled = false }
      # AKS does not expose its control plane, and Cilium replaces kube-proxy.
      kubeControllerManager = { enabled = false }
      kubeScheduler         = { enabled = false }
      kubeEtcd              = { enabled = false }
      kubeProxy             = { enabled = false }

      prometheus = {
        prometheusSpec = {
          # Every monitor of the cluster, not only those labelled with this
          # release: that of agentgateway is not.
          podMonitorSelectorNilUsesHelmValues     = false
          serviceMonitorSelectorNilUsesHelmValues = false
          ruleSelectorNilUsesHelmValues           = false
          probeSelectorNilUsesHelmValues          = false
          scrapeConfigSelectorNilUsesHelmValues   = false

          # Without a volume, each stop of the cluster would erase the history.
          retention = "${var.prometheus_retention_days}d"
          storageSpec = {
            volumeClaimTemplate = {
              spec = {
                accessModes = ["ReadWriteOnce"]
                resources   = { requests = { storage = "${var.prometheus_storage_gb}Gi" } }
              }
            }
          }
          resources = {
            requests = { cpu = "200m", memory = "1Gi" }
            limits   = { memory = "2Gi" }
          }
        }
      }

      prometheusOperator = {
        resources                = { requests = { cpu = "50m", memory = "128Mi" } }
        prometheusConfigReloader = { resources = { requests = { cpu = "10m", memory = "32Mi" } } }
        # The two Jobs that create the certificate of the webhook.
        admissionWebhooks = { patch = { resources = { requests = { cpu = "10m", memory = "32Mi" } } } }
      }
      "kube-state-metrics"       = { resources = { requests = { cpu = "50m", memory = "128Mi" } } }
      "prometheus-node-exporter" = { resources = { requests = { cpu = "50m", memory = "64Mi" } } }

      grafana = {
        resources     = { requests = { cpu = "100m", memory = "256Mi" } }
        testFramework = { enabled = false }
        sidecar = {
          resources = { requests = { cpu = "10m", memory = "64Mi" } }
          # The reload calls the Grafana API with the admin password, which is
          # refused behind the proxy (auth.basic below). Grafana finds new
          # dashboards by itself.
          dashboards = {
            skipReload       = true
            folderAnnotation = "grafana_folder"
            provider         = { foldersFromFilesStructure = true }
          }
          # Data sources are read only when Grafana starts: an init container
          # writes them before. LIST makes it end; the default, WATCH, never does.
          datasources = {
            skipReload      = true
            initDatasources = true
            watchMethod     = "LIST"
            # Alertmanager is off: a data source would point to nothing.
            alertmanager = { enabled = false }
          }
        }
      }
    })],
    # Behind oauth2-proxy, which signs users in with Entra ID, Grafana trusts the
    # name in the header: only its network policy above protects it. Without a
    # public host there is no proxy, and Grafana keeps its own sign-in.
    local.grafana_host == null ? [] : [yamlencode({
      grafana = {
        "grafana.ini" = {
          server       = { root_url = "https://${local.grafana_host}" }
          auth         = { disable_login_form = true, disable_signout_menu = true }
          "auth.basic" = { enabled = false }
          "auth.proxy" = {
            enabled         = true
            header_name     = "X-Forwarded-Preferred-Username"
            header_property = "username"
            auto_sign_up    = true
          }
          # Otherwise Grafana creates a server administrator, "admin", whom a pod
          # that reaches it could become with the header.
          security = { disable_initial_admin_creation = true }
          users    = { auto_assign_org_role = "Viewer" }
        }
      }
    })],
  )

  wait    = true
  atomic  = true
  timeout = 600

  depends_on = [
    helm_release.monitoring_support,
    kubernetes_namespace_v1.monitoring,
  ]
}

# The sidecar of Grafana loads the ConfigMaps of this chart, one per dashboard.
resource "helm_release" "dashboards" {
  count = var.monitoring_enabled ? 1 : 0

  name      = "dashboards"
  namespace = local.monitoring_namespace
  chart     = "${path.module}/../../charts/dashboards"
  version   = "0.1.0"

  values = [yamlencode({
    folder = "Plateforme"
  })]

  wait   = true
  atomic = true

  depends_on = [helm_release.kps]
}
