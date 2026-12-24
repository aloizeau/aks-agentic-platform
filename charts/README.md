# Local Helm charts

The manifests that `terraform/platform` installs. Terraform sets the values; the defaults only let the charts be tested on their own.

| Chart | Purpose |
|---|---|
| `gateway-api-crds` | Gateway API 1.7.0 CRDs, standard channel: the upstream `standard-install.yaml`, unmodified |
| `gateway` | Internal agentgateway: the `ai-gateway` Gateway, the route that serves the models, Entra ID authentication, per-user limits, user label on metrics, model prices. With `public.enabled`: the `public-gateway` Gateway on the static public IP and the `letsencrypt` ClusterIssuer |
| `models` | The models the `models` route of `gateway` serves, one `AgentgatewayModel` each: the Foundry deployments (keyless), optionally a self-hosted model and a Scaleway model whose API key External Secrets reads from Key Vault |
| `librechat-support` | What the official LibreChat chart needs next to it: the ServiceAccount and SecretStore that read Key Vault, the three ExternalSecrets that fill its Secrets (application, Meilisearch, MongoDB) and, with `chatHost`, the route on `public-gateway` |

## Change a chart

Bump `version` in its `Chart.yaml` and in the matching `helm_release` of `terraform/platform`. Terraform compares the version and the values, not the templates: without the bump, it does not see the change.

## Tests

The `charts` job of [`.github/workflows/ci.yml`](../.github/workflows/ci.yml) runs, for each chart:

1. `helm lint` and `helm unittest` (helm-unittest plugin, tests in `tests/`);
2. `helm template` piped to kubeconform, with the default values, then with each `ci/*.yaml` of the chart, which turns optional parts on.

To run `helm lint` and `helm unittest` locally:

```sh
helm lint charts/gateway
helm unittest charts/gateway
```

kubeconform checks the custom resources against the schemas in [`.schemas`](.schemas/README.md). Some of them are generated and not committed: that page says how. The CRDs themselves are not validated, as they have no published schema.
