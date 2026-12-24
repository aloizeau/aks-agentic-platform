# Local Helm charts

The manifests installed by `terraform/platform`. To test a chart, run `helm lint`, `helm unittest` (helm-unittest plugin) and kubeconform, as the `charts` job of `.github/workflows/ci.yml` does: with the default values, then with each `ci/*.yaml` of the chart. The schemas of the custom resources are in [`.schemas`](.schemas/README.md).

| Chart | Purpose |
|---|---|
| `gateway-api-crds` | Gateway API 1.7.0 CRDs, standard channel: the upstream `standard-install.yaml`, unmodified |
| `gateway` | Internal agentgateway: the `ai-gateway` Gateway, the route that serves the models, Entra ID authentication, per-user limits, user label on metrics, model prices. With `public.enabled`: the `public-gateway` Gateway on the static public IP and the `letsencrypt` ClusterIssuer |
| `models` | The models the `models` route of `gateway` serves, one `AgentgatewayModel` each: the Foundry deployments (keyless), optionally a self-hosted model and a Scaleway model whose API key External Secrets reads from Key Vault |
| `librechat-support` | What the official LibreChat chart needs next to it: the ServiceAccount and SecretStore that read Key Vault, the three Secrets External Secrets fills from it and, with `chatHost`, the route on `public-gateway` |
