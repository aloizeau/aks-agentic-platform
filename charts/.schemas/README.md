# JSON schemas of the custom resources

kubeconform validates the custom resources of the local charts against these files, so that a misspelt field fails CI. `generate.py` derives them from the CRDs of the pinned versions: do not edit them.

| Kinds | Source |
|---|---|
| `AgentgatewayParameters` | agentgateway v1.8.1, `controller/install/helm/agentgateway-crds/files/crds/` |
| `Gateway`, `HTTPRoute` | Gateway API v1.7.0, `charts/gateway-api-crds/templates/standard-install.yaml` |
| `ClusterIssuer` | cert-manager v1.22.0, `deploy/crds/` |
| `SecretStore`, `ExternalSecret` | External Secrets Operator v3.0.0, `config/crds/bases/` |

`AgentgatewayPolicy`, `AgentgatewayModel` and `AgentgatewayBackend` have no schema here, and CI skips them. To validate them, generate their schemas into another folder with `--output` and pass that folder to kubeconform with one more `-schema-location`.

CEL rules (`x-kubernetes-validations`) are not part of JSON Schema: only the API server checks them.

## Regenerate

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
