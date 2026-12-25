#!/bin/sh
# Sends the catalogue to agentregistry. Safe to run again: the registry leaves an
# entry with the same content alone. It never deletes one: an entry removed from
# the catalogue stays in the registry.
# Needs REGISTRY_URL, CATALOG_FILE and WORK_DIR.
set -eu

fail() {
  echo "Erreur : $1" >&2
  exit 1
}

answer="$WORK_DIR/answer.json"

# Every failure is worth another try: the network policy may not know this new
# pod yet.
status=0
curl --fail-with-body --silent --show-error --retry 10 --retry-delay 3 --retry-all-errors \
  --connect-timeout 5 --max-time 60 --output "$answer" \
  --header "Content-Type: application/yaml" --data-binary "@$CATALOG_FILE" \
  "$REGISTRY_URL/v0/apply" || status=$?
if [ "$status" -ne 0 ]; then
  cat "$answer" >&2 2>/dev/null || true
  fail "le registre n'a pas accepté la requête (curl : $status)."
fi

# The registry answers 200 even when it refuses every entry: only this list tells.
jq -r '.results[]? | "\(.kind // "?")/\(.name) : \(.status)" + (if .error then " (\(.error))" else "" end)' "$answer" ||
  fail "réponse du registre illisible."
jq -e '(.results | length > 0) and all(.results[]; .status != "failed")' "$answer" >/dev/null ||
  fail "le catalogue n'est pas entièrement enregistré."
echo "Catalogue enregistré."
