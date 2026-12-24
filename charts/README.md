# Local Helm charts

The manifests installed by `terraform/platform`. To test a chart, run `helm lint`, `helm unittest` (helm-unittest plugin) and kubeconform, as the `charts` job of `.github/workflows/ci.yml` does. The schemas of the custom resources are in [`.schemas`](.schemas/README.md).

| Chart | Purpose |
|---|---|
| `gateway-api-crds` | Gateway API 1.7.0 CRDs, standard channel: the upstream `standard-install.yaml`, unmodified |
| `gateway` | Internal agentgateway: the `ai-gateway` Gateway, the route that serves the models, Entra ID authentication, per-user limits, user label on metrics, model prices |
