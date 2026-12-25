#!/usr/bin/env bash
# The answer of a stopped local model is JSON inside a YAML string: checks that a
# client can read it. Needs jq on PATH.
set -uo pipefail

chart="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if ! command -v jq >/dev/null; then
  echo "ÉCHEC : jq est introuvable dans le PATH." >&2
  exit 1
fi

body="$(helm template models "$chart" --values "$chart/ci/local-stopped-values.yaml" \
  --show-only templates/local-stopped.yaml | python3 -c '
import sys, yaml
policy = yaml.safe_load(sys.stdin)
sys.stdout.write(policy["spec"]["traffic"]["directResponse"]["conditional"][0]["policy"]["body"])')"

expected='{"error":{"message":"Le modèle local est arrêté. Lancez gpu-start.ps1.","type":"server_error","code":"local_model_stopped"}}'
if [ -n "$body" ] && [ "$(jq -cS . <<<"$body")" = "$(jq -cS . <<<"$expected")" ]; then
  echo "OK : le corps est du JSON, code $(jq -r .error.code <<<"$body")"
else
  echo "ÉCHEC : corps inattendu : $body" >&2
  exit 1
fi
