#!/usr/bin/env bash
# Runs apply.sh outside a cluster: a fake curl comes first on PATH, logs its call
# and gives the answer of the test. Then renders the chart, for the name of the
# Job. Needs jq and helm.
set -uo pipefail

chart="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
failures=0

check() { # description, command...
  local description="$1"
  shift
  if ! "$@"; then
    echo "    échec : $description" >&2
    failed=1
  fi
}
equals() { [ "$1" = "$2" ] || { echo "    attendu [$2], obtenu [$1]" >&2; return 1; }; }

setup() {
  box="$root/$1"
  failed=0
  mkdir -p "$box/bin" "$box/work"
  : >"$box/curl.log"
  : >"$box/out.log"
  printf 'kind: Agent\n' >"$box/catalog.yaml"
  cat >"$box/bin/curl" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >>"$BOX/curl.log"
output=""
while [ $# -gt 0 ]; do
  [ "$1" = --output ] && output="$2"
  shift
done
[ -e "$BOX/answer" ] && cp "$BOX/answer" "$output"
exit "${CURL_STATUS:-0}"
FAKE
  chmod +x "$box/bin/curl"
}

run_apply() { # answer of the registry, environment...
  [ "$1" = none ] || printf '%s' "$1" >"$box/answer"
  shift
  env BOX="$box" PATH="$box/bin:$PATH" WORK_DIR="$box/work" CATALOG_FILE="$box/catalog.yaml" \
    REGISTRY_URL=http://registry.example:12121 \
    "$@" sh "$chart/files/apply.sh" >"$box/out.log" 2>&1
}

every_document_accepted_is_a_success() {
  run_apply '{"results":[{"kind":"MCPServer","name":"kagent","status":"created"},{"kind":"Agent","name":"a","status":"unchanged"},{"kind":"Agent","name":"b","status":"configured"}]}'
  check "code de sortie" equals "$?" 0
  check "résultat affiché" grep -qF "Agent/a : unchanged" "$box/out.log"
  check "un seul appel" equals "$(grep -c '' "$box/curl.log")" 1
  # Without them, a pod the network policy does not know yet fails at once, and a
  # registry that never answers holds the Job until its deadline.
  local option
  for option in '--fail-with-body' '--retry 10' '--retry-delay 3' '--retry-all-errors' '--connect-timeout 5' '--max-time 60'; do
    check "option $option" grep -qF -- " $option " <<<" $(cat "$box/curl.log") "
  done
  check "adresse" grep -qE ' http://registry\.example:12121/v0/apply$' "$box/curl.log"
  check "corps YAML, octet pour octet" grep -qF -- "--header Content-Type: application/yaml --data-binary @$box/catalog.yaml" "$box/curl.log"
}

# The registry answers 200 whatever happens to the documents.
one_failed_document_fails_the_job() {
  run_apply '{"results":[{"kind":"MCPServer","name":"kagent","status":"created"},{"kind":"Agent","name":"a","status":"failed","error":"spec.title: invalid format"}]}'
  check "code non nul" [ "$?" -ne 0 ]
  check "cause affichée" grep -qF "Agent/a : failed (spec.title: invalid format)" "$box/out.log"
}

an_empty_list_fails_the_job() {
  run_apply '{"results":[]}'
  check "code non nul" [ "$?" -ne 0 ]
  check "cause affichée" grep -qF "Erreur :" "$box/out.log"
}

an_unexpected_answer_fails_the_job() {
  local answer
  for answer in '{}' '{"results":null}' '<html></html>' '' none; do
    rm -f "$box/answer" "$box/work/"*
    run_apply "$answer"
    check "[$answer] : code non nul" [ "$?" -ne 0 ]
    check "[$answer] : cause affichée" grep -qF "Erreur :" "$box/out.log"
  done
}

an_http_error_fails_the_job() {
  run_apply '{"title":"Bad Request"}' CURL_STATUS=22
  check "code non nul" [ "$?" -ne 0 ]
  check "réponse affichée" grep -qF "Bad Request" "$box/out.log"
  check "code de curl affiché" grep -qF "curl : 22" "$box/out.log"
}

# The template of a Job cannot change: whatever changes it must change its name.
job_name() { helm template registry-catalog "$chart" --values "$chart/ci/values.yaml" --show-only templates/job.yaml "$@" | sed -n 's/^  name: //p'; }

the_job_name_follows_the_content() {
  local reference changed
  reference="$(job_name)"
  check "nom lu" grep -qE '^registry-catalog-[0-9.]+-[0-9a-f]{8}$' <<<"$reference"
  check "même contenu, même nom" equals "$(job_name)" "$reference"
  for changed in 'agents[0].description=autre' 'agents[0].name=autre' mcpUrl=http://autre.example/mcp \
    registryUrl=http://autre.example image.tag=1.37.5; do
    check "$changed : nom différent" [ "$(job_name --set "$changed" --set agents[1].name=second-agent)" != "$(job_name --set agents[1].name=second-agent)" ]
  done
}

tests=(
  every_document_accepted_is_a_success
  one_failed_document_fails_the_job
  an_empty_list_fails_the_job
  an_unexpected_answer_fails_the_job
  an_http_error_fails_the_job
  the_job_name_follows_the_content
)
for test in "${tests[@]}"; do
  setup "$test"
  "$test"
  if [ "$failed" -eq 0 ]; then
    echo "ok    $test"
  else
    echo "ÉCHEC $test"
    sed 's/^/    | /' "$box/out.log" >&2
    failures=$((failures + 1))
  fi
done
echo "${#tests[@]} tests, $failures en échec"
[ "$failures" -eq 0 ]
