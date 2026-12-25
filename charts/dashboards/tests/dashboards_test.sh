#!/usr/bin/env bash
# Checks files/*.json without Grafana: the JSON model, the PromQL syntax and the
# metric and label names. Needs jq and promtool on PATH.
set -uo pipefail

chart="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
failures=0

fail() {
  echo "ÉCHEC $1" >&2
  failures=$((failures + 1))
}

for tool in jq promtool; do
  if ! command -v "$tool" >/dev/null; then
    echo "ÉCHEC : $tool est introuvable dans le PATH." >&2
    echo "La version et l'empreinte de promtool sont dans .github/workflows/ci.yml." >&2
    exit 1
  fi
done

shopt -s nullglob
files=("$chart"/files/*.json)
if [ "${#files[@]}" -ne 2 ]; then
  fail "deux tableaux de bord attendus dans files/, ${#files[@]} trouvé(s)"
fi

# The names Prometheus knows: a histogram has three, none of them bare.
known="$(awk '
  /^#/ || NF == 0 || $1 == "labels" { next }
  $1 == "histogram" { print $2 "_bucket"; print $2 "_sum"; print $2 "_count"; next }
  { print $2 }' "$chart/tests/metrics.txt")"

# What is left of a query without its strings, matchers, ranges, label lists,
# functions, keywords and numbers: the metric names.
metric_names() {
  sed -E 's/"([^"\\]|\\.)*"//g; s/\{[^}]*\}//g; s/\[[^]]*\]//g' <<<"$1" |
    sed -E 's/\b(by|without|on|ignoring|group_left|group_right) *\([^)]*\)//g' |
    grep -oP '(?<![\w:.])[a-zA-Z_:][\w:]*+(?!\s*\()' |
    grep -vxE 'and|or|unless|bool|offset|atan2|inf|nan|by|without|on|ignoring|group_left|group_right'
}

# The labels a query names: in its matchers, and in the lists of by, without...
label_names() {
  local bare
  bare="$(sed -E 's/"([^"\\]|\\.)*"//g' <<<"$1")"
  {
    grep -oP '\{[^}]*\}' <<<"$bare" | grep -oP '[a-zA-Z_]\w*(?=\s*(=|!))'
    grep -oP '\b(by|without|on|ignoring|group_left|group_right)\s*\(\K[^)]*' <<<"$bare" | grep -oP '[a-zA-Z_]\w*'
  } | sort -u
}

# The labels a metric has, from metrics.txt.
labels_of() {
  awk -v metric="$1" '
    metric ~ /_bucket$/ && !le++ { print "le" }
    $1 == "labels" && index(metric, $2) == 1 { for (i = 3; i <= NF; i++) print $i }' "$chart/tests/metrics.txt"
}

# rule <file> <description> <jq filter>: the filter lists the offenders.
rule() {
  local found
  if ! found="$(jq -r "[$3] | map(tostring) | join(\", \")" "$1" 2>&1)" || [ -n "$found" ]; then
    fail "$(basename "$1") : $2 : $found"
  fi
}

check_model() {
  local file="$1"
  # Rows only separate panels, and hold them when collapsed.
  local panels='def panels: .panels[] | ., (.panels // [])[]; def charts: panels | select(.type != "row");'

  rule "$file" "title et uid sont obligatoires" \
    '("title", "uid") as $key | select((.[$key] | type) != "string" or .[$key] == "") | $key'
  rule "$file" "schemaVersion doit valoir 42" 'select(.schemaVersion != 42) | .schemaVersion // "absent"'
  rule "$file" "clé réservée à l'import à la main" '("id", "__inputs", "__requires") as $key | select(has($key)) | $key'
  rule "$file" "identifiant de panneau en double" \
    "$panels"' [panels.id] | group_by(.)[] | select(length > 1 or .[0] == null) | .[0]'
  rule "$file" "source de données autre que prometheus" \
    '.. | objects | select(has("datasource")) | .datasource
      | select(. != {type: "prometheus", uid: "prometheus"}) | tojson'
  rule "$file" "panneau sans source, sans description ou sans requête" \
    "$panels"' charts | select(.datasource == null or (.description // "") == "" or (.targets // []) == []) | .title'
  rule "$file" "requête sans expression" \
    "$panels"' charts | select(any(.targets[]?; (.expr // "") == "")) | .title'

  # The meaning of the labels, see policy-metrics.yaml of the gateway chart.
  rule "$file" "un panneau par modèle ou par famille doit expliquer « other »" \
    "$panels"' charts
      | select(any(.targets[]?.expr // ""; test("agentgateway_") and test("by \\([^)]*(model|family)")))
      | select(.description // "" | contains("« other »") | not) | .title'
  rule "$file" "une requête refusée porte model=\"other\" : pas de statut HTTP par modèle" \
    '.. | objects | .expr? | strings | select(test("agentgateway_requests_total") and test("\\b(model|family)\\b"))'
  rule "$file" "les jetons d'entrée contiennent ceux du cache : un seul type de jeton par requête" \
    '.. | objects | .expr? | strings | select(test("token_usage"))
      | select(test("gen_ai_token_type=\"(input|output)\"") | not)'
}

check_query() {
  local name="$1" expr="$2" query metrics metric output allowed="" label
  # Grafana replaces these before it sends the query.
  query="$(sed -E 's/\$__(rate_interval|interval|range)\b/5m/g; s/\$(\{[^}]*\}|[A-Za-z_]+)/x/g' <<<"$expr")"
  if ! output="$(promtool --experimental promql format "$query" 2>&1)"; then
    fail "$name : expression invalide : $expr
      $output"
    return
  fi

  # A name written as a matcher would escape the check below.
  if [[ "$query" == *__name__* || "$query" =~ \{[[:space:]]*\" ]]; then
    fail "$name : écrire le nom de la métrique devant les accolades : $expr"
    return
  fi
  metrics="$(metric_names "$query")"
  if [ -z "$metrics" ]; then
    fail "$name : aucune métrique dans : $expr"
    return
  fi
  while read -r metric; do
    allowed+="$(labels_of "$metric")"$'\n'
    grep -qxF -- "$metric" <<<"$known" ||
      fail "$name : métrique absente de tests/metrics.txt : $metric"
    # The public gateway and the router of Agent Substrate expose the same names.
    if [[ "$metric" == agentgateway_* ]] &&
      grep -qP "\b$metric\b(?!\{[^}]*gateway=\"agentgateway-system/ai-gateway\")" <<<"$query"; then
      fail "$name : $metric doit être limitée à la passerelle interne : $expr"
    fi
  done <<<"$metrics"
  while read -r label; do
    [ -z "$label" ] || grep -qxF -- "$label" <<<"$allowed" ||
      fail "$name : étiquette « $label » inconnue pour $(paste -sd ' ' <<<"$metrics") : $expr"
  done < <(label_names "$query")
}

for file in "${files[@]}"; do
  name="$(basename "$file")"
  before=$failures
  if ! jq empty "$file"; then
    fail "$name : JSON invalide"
    continue
  fi
  check_model "$file"
  count=0
  while IFS= read -r expr; do
    count=$((count + 1))
    check_query "$name" "$(jq -r . <<<"$expr")"
  done < <(jq -c '.. | objects | .expr? | strings' "$file")
  [ "$count" -gt 0 ] || fail "$name : aucune requête"
  [ "$failures" -gt "$before" ] || echo "ok   $name ($count requêtes)"
done

for key in uid title; do
  duplicates="$(for file in "${files[@]}"; do jq -r ".$key" "$file"; done | sort | uniq -d)"
  [ -z "$duplicates" ] || fail "$key en double : $duplicates"
done

[ "$failures" -eq 0 ]
