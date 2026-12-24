#!/usr/bin/env bash
# Generate the agentgateway schemas that are not committed. See README.md.
set -euo pipefail

: "${AGENTGATEWAY_VERSION:?set it to the value in .github/workflows/ci.yml}"
: "${AGENTGATEWAY_CRDS_SHA256:?set it to the value in .github/workflows/ci.yml}"

schemas="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# templates/crds.yaml of that chart is only a Helm loop over these files.
source="https://raw.githubusercontent.com/agentgateway/agentgateway/${AGENTGATEWAY_VERSION}/controller/install/helm/agentgateway-crds/files/crds"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# One file, hence one checksum. The order matters.
for plural in agentgatewaybackends agentgatewaymodels agentgatewaypolicies; do
  curl -fsSL --retry 3 "$source/agentgateway.dev_$plural.yaml" >> "$work/crds.yaml"
done
echo "$AGENTGATEWAY_CRDS_SHA256  $work/crds.yaml" | sha256sum -c -

python3 "$schemas/generate.py" "$work/crds.yaml" \
  --only AgentgatewayBackend/v1alpha1 AgentgatewayModel/v1alpha1 AgentgatewayPolicy/v1alpha1
