#!/usr/bin/env bash
# Generate the schema of the KAITO Workspace, which is not committed. See
# README.md.
set -euo pipefail

# The version of the KAITO add-on on AKS 1.37, and the checksum of its CRD.
KAITO_VERSION=v0.6.0
CRD_SHA256=0e26a0eebc49c3c4faf1ae58b9cc7444b9928f4da8614f5ffd74846e6bc40bcb

schemas="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

crd="$work/kaito.sh_workspaces.yaml"
curl -fsSL --retry 3 -o "$crd" \
  "https://raw.githubusercontent.com/kaito-project/kaito/${KAITO_VERSION}/charts/kaito/workspace/crds/kaito.sh_workspaces.yaml"
echo "$CRD_SHA256  $crd" | sha256sum -c -

# The kind is named: if it disappears upstream, this fails here.
python3 "$schemas/generate.py" "$crd" --only Workspace/v1beta1
