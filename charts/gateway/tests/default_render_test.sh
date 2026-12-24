#!/usr/bin/env bash
# default_render_is_unchanged: with the agents, the MCP route and the kagent
# host left out, the chart must render what version 0.2.0 rendered, byte for
# byte. golden/ holds the renders of that version.
set -uo pipefail

chart="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
golden="$chart/tests/golden"
failures=0

compare() { # name, helm arguments...
  local name="$1"
  shift
  if diff -u "$golden/$name.yaml" <(helm template gateway "$chart" --namespace agentgateway-system "$@"); then
    echo "ok   default_render_is_unchanged ($name)"
  else
    echo "ÉCHEC default_render_is_unchanged ($name)" >&2
    failures=$((failures + 1))
  fi
}

compare default
compare public --values "$golden/public.values.yaml"

[ "$failures" -eq 0 ]
