# Local Helm charts

The manifests installed by `terraform/platform`. To test a chart, run `helm lint`, `helm unittest` (helm-unittest plugin) and `helm template . | kubeconform -strict -ignore-missing-schemas -summary` from its folder.

| Chart | Purpose |
|---|---|
