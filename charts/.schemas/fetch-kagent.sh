#!/usr/bin/env bash
# Generate the kagent and Agent Substrate schemas, none of which is committed.
# See README.md.
set -euo pipefail

# The tags terraform/platform installs, and the checksum of each CRD file there.
KAGENT_VERSION=v1.1.1
SUBSTRATE_VERSION=v1.1.0

schemas="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The templates of both CRD charts are plain YAML.
kagent="https://raw.githubusercontent.com/kagent-dev/kagent/${KAGENT_VERSION}/helm/kagent-crds/templates"
substrate="https://raw.githubusercontent.com/kagent-dev/substrate/${SUBSTRATE_VERSION}/charts/substrate-crds/templates"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Some Substrate files have no document separator: they are not concatenated.
files=()
while read -r checksum source file; do
  url="${!source}/$file"
  curl -fsSL --retry 3 -o "$work/$file" "$url"
  echo "$checksum  $work/$file" | sha256sum -c -
  files+=("$work/$file")
done <<'CRDS'
7c9b5fb9df76588d8f27b3c2a95fd89416779355808e686bcaa8cb3258567bbc kagent api.kagent.dev_agents.yaml
09d36de1eb9ffae6f34f945a57fc780e1448bf26fc0233c5b136ca1fcdf29b58 kagent api.kagent.dev_agenttemplates.yaml
15fbc61524a469f343eecb9ec923a69d7621d35ad4e9a0db681f2444d6f1ae74 kagent api.kagent.dev_egresspolicies.yaml
c4933e77494fc3bf071d1faf390d4126d59671c35174839d21f13b3937f49c6a kagent api.kagent.dev_harnesses.yaml
9d32e273cca60efd685353f3b317f9130b9a9d569b00894a1e7e4b6814a47da4 kagent api.kagent.dev_modelconfigs.yaml
f32f053f790dcf271772583f933462131b5f01f2683a5da2c092b0cc11ef60f6 kagent api.kagent.dev_modelproviderconfigs.yaml
681292e9977d0bd6250f54e85e279c97e09d98ac6d791d6af0c7a656b9452d61 kagent api.kagent.dev_remotemcpservers.yaml
231516d135d2ae9c355a8f07331dc7520f5ca8445332ea0b469f32fee6784c42 kagent api.kagent.dev_sandboxtemplates.yaml
d53881bf80dc674781fce25d5d9f3d7b66f7bb064a4d26c768deaed508d48761 substrate ate.dev_csidriverconfigs.yaml
d042a76f5d22d75be4bbcd6971c9d2981c451331c4690e7937e387339c6ae630 substrate ate.dev_sandboxconfigs.yaml
3337b5b5778f824fa47ae4e946743f8bb6aa62c3505be66dbbc12951f841db91 substrate ate.dev_workerpools.yaml
CRDS

# Every kind is named: a kind that disappears upstream fails here.
python3 "$schemas/generate.py" "${files[@]}" \
  --only Agent/v1alpha3 AgentTemplate/v1alpha3 EgressPolicy/v1alpha3 Harness/v1alpha3 \
  ModelConfig/v1alpha3 ModelProviderConfig/v1alpha3 RemoteMCPServer/v1alpha3 SandboxTemplate/v1alpha3 \
  CSIDriverConfig/v1 SandboxConfig/v1 WorkerPool/v1
