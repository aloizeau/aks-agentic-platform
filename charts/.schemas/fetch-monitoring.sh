#!/usr/bin/env bash
# Generate the schemas of the Prometheus Operator monitors, which are not
# committed. See README.md.
set -euo pipefail

# The appVersion of the kube-prometheus-stack chart terraform/platform installs,
# and the checksum of each CRD file there.
PROMETHEUS_OPERATOR_VERSION=v0.96.0

schemas="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source="https://raw.githubusercontent.com/prometheus-operator/prometheus-operator/${PROMETHEUS_OPERATOR_VERSION}/example/prometheus-operator-crd"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

files=()
while read -r checksum file; do
  curl -fsSL --retry 3 -o "$work/$file" "$source/$file"
  echo "$checksum  $work/$file" | sha256sum -c -
  files+=("$work/$file")
done <<'CRDS'
c5c36f8972d1a4e61a1c24394c401fbb2b872698e7630268aff3dae9a303a86c monitoring.coreos.com_podmonitors.yaml
df0799848d7fcb2beb7c58fbb9443f532a472f55ea12935344c5af8737a3ca75 monitoring.coreos.com_servicemonitors.yaml
CRDS

# Every kind is named: a kind that disappears upstream fails here.
python3 "$schemas/generate.py" "${files[@]}" --only PodMonitor/v1 ServiceMonitor/v1
