# JSON schemas of the custom resources

kubeconform validates the custom resources of the local charts against these files, so that a misspelt field fails CI. `generate.py` derives them from the CRDs of the pinned versions: do not edit them.

| Kinds | Source |
|---|---|
| `AgentgatewayParameters` | agentgateway v1.8.1, `controller/install/helm/agentgateway-crds/files/crds/` |
| `Gateway`, `HTTPRoute` | Gateway API v1.7.0, `charts/gateway-api-crds/templates/standard-install.yaml` |
| `ClusterIssuer` | cert-manager v1.22.0, `deploy/crds/` |
| `SecretStore`, `ExternalSecret` | External Secrets Operator v3.0.0, `config/crds/bases/` |

Some upstream schemas are generated at check time rather than committed: `AgentgatewayPolicy`, `AgentgatewayModel` and `AgentgatewayBackend`. `fetch-agentgateway.sh` downloads their CRDs, checks them against a checksum and writes the schemas here, where git ignores them. CI runs it before kubeconform. To do the same locally, with the two values of the `charts` job in `.github/workflows/ci.yml`:

```sh
AGENTGATEWAY_VERSION=<version> AGENTGATEWAY_CRDS_SHA256=<checksum> charts/.schemas/fetch-agentgateway.sh
```

For a new agentgateway version, change both values: the checksum is that of the three CRD files, concatenated in the order of the script.

The schemas of every kagent and Agent Substrate kind are generated the same way, by `fetch-kagent.sh`:

| Kinds | Source |
|---|---|
| `Agent`, `AgentTemplate`, `EgressPolicy`, `Harness`, `ModelConfig`, `ModelProviderConfig`, `RemoteMCPServer`, `SandboxTemplate` (`api.kagent.dev/v1alpha3`) | kagent v1.1.1, `helm/kagent-crds/templates/` |
| `CSIDriverConfig`, `SandboxConfig`, `WorkerPool` (`ate.dev/v1`) | Agent Substrate v1.1.0, `charts/substrate-crds/templates/` |

The tags and the checksum of each CRD file are in the script. CI runs it before kubeconform; locally:

```sh
charts/.schemas/fetch-kagent.sh
```

For a new version, change the tag and the checksums in the script, and the version in `terraform/platform/kagent.tf`.

The schemas of the Prometheus Operator monitors are generated the same way, by `fetch-monitoring.sh`:

| Kinds | Source |
|---|---|
| `PodMonitor`, `ServiceMonitor` (`monitoring.coreos.com/v1`) | prometheus-operator v0.96.0, `example/prometheus-operator-crd/` |

The tag and the checksums are in the script. CI runs it before kubeconform; locally:

```sh
charts/.schemas/fetch-monitoring.sh
```

The tag is the `appVersion` of the kube-prometheus-stack chart: for a new version, change it and the checksums in the script, and the version in `terraform/platform/monitoring.tf`.

The schema of the KAITO `Workspace` is generated the same way, by `fetch-kaito.sh`:

| Kinds | Source |
|---|---|
| `Workspace` (`kaito.sh/v1beta1`) | KAITO v0.6.0, `charts/kaito/workspace/crds/` |

The tag and the checksum are in the script. CI runs it before kubeconform; locally:

```sh
charts/.schemas/fetch-kaito.sh
```

The tag is the version of the add-on that AKS installs: it follows the Kubernetes version of the cluster, not a value of this repository.

CEL rules (`x-kubernetes-validations`) are not part of JSON Schema: only the API server checks them.

## Regenerate the committed schemas

Needs Python 3 with PyYAML, and a checkout of each project at the tag above. From the root of this repository:

```sh
python3 charts/.schemas/generate.py \
  <agentgateway>/controller/install/helm/agentgateway-crds/files/crds/agentgateway.dev_agentgatewayparameters.yaml \
  charts/gateway-api-crds/templates/standard-install.yaml \
  <cert-manager>/deploy/crds/cert-manager.io_clusterissuers.yaml \
  <external-secrets>/config/crds/bases/external-secrets.io_externalsecrets.yaml \
  <external-secrets>/config/crds/bases/external-secrets.io_secretstores.yaml \
  --only AgentgatewayParameters/v1alpha1 Gateway/v1 HTTPRoute/v1 ClusterIssuer/v1 SecretStore/v1 ExternalSecret/v1
```
