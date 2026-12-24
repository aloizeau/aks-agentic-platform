# Local Helm charts

The manifests installed by `terraform/platform`. To test a chart, run `helm lint`, `helm unittest` (helm-unittest plugin) and `helm template . | kubeconform -strict -ignore-missing-schemas -summary` from its folder.

| Chart | Purpose |
|---|---|
| `gateway-api-crds` | Gateway API 1.7.0 CRDs, standard channel: the upstream `standard-install.yaml`, unmodified |
