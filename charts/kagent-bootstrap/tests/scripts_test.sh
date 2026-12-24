#!/usr/bin/env bash
# Runs the scripts of files/ outside a cluster: fake kubectl, curl and psql come
# first on PATH and log their calls. Needs jq, as token.sh does.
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
count() { grep -cE -- "$1" "$2" 2>/dev/null || true; }
absent() { ! grep -qF -- "$1" "$2"; }

# A new sandbox: fake commands, an empty cluster, empty logs.
setup() {
  box="$root/$1"
  failed=0
  mkdir -p "$box/bin" "$box/work" "$box/cluster" "$box/token" "$box/created"
  : >"$box/kubectl.log"
  : >"$box/curl.log"
  : >"$box/psql.log"
  printf 'fake binary\n' >"$box/release"

  # One file per object in $box/cluster, named kind.namespace.name.
  cat >"$box/bin/kubectl" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >>"$BOX/kubectl.log"
if [ -n "${KUBECTL_FAILS:-}" ] && [[ "$*" =~ $KUBECTL_FAILS ]]; then
  echo "Error from server (Forbidden)" >&2
  exit 1
fi
args=("$@")
namespace="" name="" output="" from="" file=""
for ((i = 0; i < ${#args[@]}; i++)); do
  case "${args[i]}" in
    --namespace | --secret-namespace) namespace="${args[i + 1]}" ;;
    --name) name="${args[i + 1]}" ;;
    --output) output="${args[i + 1]}" ;;
    --filename) file="${args[i + 1]}" ;;
    --from-file=ca.crt=*) from="${args[i]#--from-file=ca.crt=}" ;;
  esac
done
case "$1 $2" in
  "get secret" | "get configmap")
    object="$BOX/cluster/$2.$namespace.$3"
    if [ ! -e "$object" ]; then
      [[ " $* " == *" --ignore-not-found "* ]] && exit 0
      echo "NotFound" >&2
      exit 1
    fi
    # A pool is a file that holds the generation of its certificate.
    case "$2 $output" in
      *" name") echo "$2/$3" ;;
      'secret jsonpath={.data.tls\.crt}')
        printf -- '-----BEGIN CERTIFICATE-----\n%s\n%s\n' "$3" "$(cat "$object")" | base64 -w0
        ;;
      'configmap jsonpath={.data.ca\.crt}') cat "$object" ;;
      *) exit 1 ;;
    esac
    ;;
  "ate admin")
    # The real kubectl finds the plugin on PATH.
    command -v kubectl-ate >/dev/null || { echo "unknown command ate" >&2; exit 1; }
    echo generation-1 >"$BOX/cluster/secret.$namespace.$name"
    ;;
  "create secret")
    [ "$3" = generic ] || exit 1
    touch "$BOX/cluster/secret.$namespace.$4"
    cp "$from" "$BOX/created/$4"
    ;;
  "create configmap")
    if [[ " $* " == *" --dry-run=client "* ]]; then
      echo "manifest configmap.$namespace.$3"
      cat "$from"
      exit 0
    fi
    cp "$from" "$BOX/cluster/configmap.$namespace.$3"
    cp "$from" "$BOX/created/$3"
    ;;
  "replace --namespace")
    read -r _ object <"$file"
    [ "${object%.*}" = "configmap.$namespace" ] && [ -e "$BOX/cluster/$object" ] || exit 1
    tail -n +2 "$file" >"$BOX/cluster/$object"
    ;;
  *) exit 1 ;;
esac
FAKE

  cat >"$box/bin/curl" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >>"$BOX/curl.log"
output=""
while [ $# -gt 0 ]; do
  [ "$1" = --output ] && output="$2"
  shift
done
cp "$BOX/release" "$output"
exit "${CURL_STATUS:-0}"
FAKE

  # Logs its arguments and, apart, the environment the script gives it.
  cat >"$box/bin/psql" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >>"$BOX/psql.log"
echo "$PGPASSWORD|$PGOPTIONS|$PGUSER|$PGDATABASE|$PGSSLMODE" >>"$BOX/psql.env"
exit "${PSQL_STATUS:-0}"
FAKE
  chmod +x "$box/bin/"*
}

run_pki() {
  env BOX="$box" PATH="$box/bin:$PATH" WORK_DIR="$box/work" \
    KUBECTL_ATE_URL=https://github.example/kubectl-ate-linux-amd64 \
    KUBECTL_ATE_SHA256="$(sha256sum "$box/release" | cut -d' ' -f1)" \
    "$@" sh "$chart/files/pki.sh" >"$box/out.log" 2>&1
}

run_token() {
  printf 'federated-assertion' >"$box/assertion"
  env BOX="$box" PATH="$box/bin:$PATH" TOKEN_DIR="$box/token" \
    AZURE_FEDERATED_TOKEN_FILE="$box/assertion" AZURE_CLIENT_ID=client-1 AZURE_TENANT_ID=tenant-1 \
    AZURE_AUTHORITY_HOST=https://login.example/ \
    "$@" sh "$chart/files/token.sh" >"$box/out.log" 2>&1
}

run_db_prep() {
  printf 'entra-access-token' >"$box/token/access-token"
  env BOX="$box" PATH="$box/bin:$PATH" TOKEN_DIR="$box/token" SQL_DIR="$chart/files" \
    PGHOST=pg.example PGUSER=id-db-prep PGDATABASE=kagent PGSSLMODE=require \
    KAGENT_OWNER_PASSWORD=pw-ko KAGENT_READWRITE_PASSWORD=pw-krw \
    SUBSTRATE_OWNER_PASSWORD=pw-so SUBSTRATE_READWRITE_PASSWORD=pw-srw \
    "$@" sh "$chart/files/db-prep.sh" >"$box/out.log" 2>&1
}

pki_creates_every_object_on_an_empty_cluster() {
  run_pki
  check "code de sortie" equals "$?" 0
  check "objets du cluster" equals "$(ls "$box/cluster" | sort | tr '\n' ' ')" \
    "$(printf '%s\n' \
      secret.ate-system.actor-id-jwt-pool \
      secret.ate-system.actor-id-ca-pool \
      secret.ate-system.egress-mitm-ca-pool \
      secret.ate-system.actor-id-ca-certs \
      secret.podcertificate-controller-system.service-dns-ca-pool \
      secret.podcertificate-controller-system.pod-identity-ca-pool \
      secret.podcertificate-controller-system.postgres-ca-pool \
      configmap.agentgateway-system.substrate-service-dns-ca | sort | tr '\n' ' ')"
  check "cinq pools de certificats" equals \
    "$(count '^ate admin make-ca-pool --name [a-z-]+ --secret-namespace [a-z-]+ --ca-id 1 --key-type ECDSAP384$' "$box/kubectl.log")" 5
  check "un pool JWT" equals \
    "$(count '^ate admin make-jwt-pool --name actor-id-jwt-pool --secret-namespace ate-system$' "$box/kubectl.log")" 1
  check "copie de actor-id-ca-pool" grep -qx actor-id-ca-pool "$box/created/actor-id-ca-certs"
  check "copie de service-dns-ca-pool" grep -qx service-dns-ca-pool "$box/created/substrate-service-dns-ca"
}

pki_second_run_changes_nothing() {
  run_pki
  check "première exécution" equals "$?" 0
  : >"$box/kubectl.log"
  run_pki
  check "seconde exécution" equals "$?" 0
  # The eight objects, then the two certificates it compares.
  check "dix lectures" equals "$(count '^get ' "$box/kubectl.log")" 10
  check "aucun autre appel" equals "$(count '^get ' "$box/kubectl.log")" "$(count '' "$box/kubectl.log")"
}

# The namespace of a pool can be deleted without the copy the gateway reads.
pki_replaces_a_stale_copy_for_the_gateway() {
  local copy="$box/cluster/configmap.agentgateway-system.substrate-service-dns-ca"
  local pool="$box/cluster/secret.podcertificate-controller-system.service-dns-ca-pool"
  run_pki
  check "première exécution" equals "$?" 0
  local object
  for object in "$box/cluster/"secret.*; do echo generation-2 >"$object"; done
  : >"$box/kubectl.log"
  run_pki
  check "seconde exécution" equals "$?" 0
  check "copie du certificat courant" equals "$(cat "$copy")" \
    "$(printf -- '-----BEGIN CERTIFICATE-----\nservice-dns-ca-pool\ngeneration-2')"
  check "une seule écriture" equals \
    "$(grep -vE '^get |--dry-run=client' "$box/kubectl.log" | cut -d' ' -f1-3)" "replace --namespace agentgateway-system"
  check "pool jamais remplacé" equals "$(cat "$pool")" generation-2
  check "remplacement affiché" grep -qF "substrate-service-dns-ca : remplacé" "$box/out.log"
}

# A copy or a pool that cannot be read is not a different one.
pki_replaces_no_copy_when_a_certificate_cannot_be_read() {
  run_pki
  check "première exécution" equals "$?" 0
  local copy="$box/cluster/configmap.agentgateway-system.substrate-service-dns-ca" refused
  echo stale >"$copy"
  for refused in '^get configmap .*jsonpath' '^get secret service-dns-ca-pool .*jsonpath'; do
    : >"$box/kubectl.log"
    run_pki KUBECTL_FAILS="$refused"
    check "$refused : code non nul" [ "$?" -ne 0 ]
    check "$refused : appel refusé atteint" equals "$(count "$refused" "$box/kubectl.log")" 1
    check "$refused : aucune écriture" equals "$(count '^(create|replace|ate) ' "$box/kubectl.log")" 0
  done
  check "copie intacte" equals "$(cat "$copy")" stale
}

pki_creates_only_what_is_missing() {
  touch "$box/cluster/secret.ate-system.actor-id-ca-pool"
  run_pki
  check "code de sortie" equals "$?" 0
  check "pool existant conservé" equals "$(count '^ate .*--name actor-id-ca-pool ' "$box/kubectl.log")" 0
  check "quatre pools créés" equals "$(count '^ate admin make-ca-pool ' "$box/kubectl.log")" 4
}

pki_stops_on_a_wrong_checksum() {
  run_pki KUBECTL_ATE_SHA256=0000000000000000000000000000000000000000000000000000000000000000
  check "code non nul" [ "$?" -ne 0 ]
  check "cause affichée" grep -qF "empreinte inattendue" "$box/out.log"
  check "aucun appel kubectl" equals "$(count '' "$box/kubectl.log")" 0
}

# An unreadable object is not a missing one.
pki_creates_nothing_when_the_api_refuses_to_answer() {
  run_pki KUBECTL_FAILS=.
  check "code non nul" [ "$?" -ne 0 ]
  check "arrêt au premier appel" equals "$(count '' "$box/kubectl.log")" 1
}

token_is_written_and_never_shown() {
  printf '{"token_type":"Bearer","access_token":"entra-access-token"}' >"$box/release"
  run_token
  check "code de sortie" equals "$?" 0
  check "jeton écrit" equals "$(cat "$box/token/access-token" 2>/dev/null)" entra-access-token
  check "jeton lisible par son seul propriétaire" equals "$(stat -c %a "$box/token/access-token" 2>/dev/null)" 600
  check "aucun autre fichier" equals "$(ls "$box/token")" access-token
  check "jeton absent du journal" absent entra-access-token "$box/out.log"
  check "assertion absente de la ligne de commande" absent federated-assertion "$box/curl.log"
  check "portée PostgreSQL" grep -qF 'scope=https://ossrdbms-aad.database.windows.net/.default' "$box/curl.log"
  check "point de jeton du tenant" grep -qF 'https://login.example/tenant-1/oauth2/v2.0/token' "$box/curl.log"
}

token_failure_stops_the_job() {
  printf '{"error":"invalid_client","error_description":"AADSTS700213: no match"}' >"$box/release"
  run_token CURL_STATUS=22
  check "code non nul" [ "$?" -ne 0 ]
  check "aucun jeton" [ ! -e "$box/token/access-token" ]
  check "cause affichée" grep -qF AADSTS700213 "$box/out.log"
}

token_missing_from_the_answer_stops_the_job() {
  printf '{}' >"$box/release"
  run_token
  check "code non nul" [ "$?" -ne 0 ]
  check "cause affichée" grep -qF "sans jeton" "$box/out.log"
  check "aucun jeton" [ ! -e "$box/token/access-token" ]
}

db_prep_refuses_an_empty_password() {
  local name
  for name in KAGENT_OWNER_PASSWORD KAGENT_READWRITE_PASSWORD SUBSTRATE_OWNER_PASSWORD SUBSTRATE_READWRITE_PASSWORD; do
    run_db_prep "$name="
    check "$name vide : code non nul" [ "$?" -ne 0 ]
    check "$name vide : variable nommée" grep -qF "$name" "$box/out.log"
  done
  check "psql jamais appelé" equals "$(count '' "$box/psql.log")" 0
}

db_prep_runs_both_scripts_in_a_single_transaction_each() {
  run_db_prep
  check "code de sortie" equals "$?" 0
  check "deux appels" equals "$(count '' "$box/psql.log")" 2
  check "une transaction chacun, arrêt à la première erreur" equals \
    "$(count '--set=ON_ERROR_STOP=1 .*--single-transaction ' "$box/psql.log")" 2
  local prefix
  for prefix in kagent substrate; do
    local line="$box/$prefix.line"
    grep -F -- "--file=$chart/files/$prefix-setup.sql" "$box/psql.log" >"$line"
    check "$prefix : un appel" equals "$(count '' "$line")" 1
    local argument
    for argument in schema="$prefix" owner_role="${prefix}_owner" owner_user="${prefix}_owner_user" \
      readwrite_role="${prefix}_readwrite" readwrite_user="${prefix}_readwrite_user"; do
      check "$prefix : $argument" grep -qF -- "--set=${prefix}_$argument " "$line"
    done
    check "$prefix : mot de passe owner" grep -qF -- "\\getenv ${prefix}_owner_password ${prefix^^}_OWNER_PASSWORD" "$line"
    check "$prefix : mot de passe readwrite" grep -qF -- "\\getenv ${prefix}_readwrite_password ${prefix^^}_READWRITE_PASSWORD" "$line"
  done
  check "connexion" equals "$(sort -u "$box/psql.env")" \
    'entra-access-token|-c createrole_self_grant=set,inherit|id-db-prep|kagent|require'
}

db_prep_shows_no_secret() {
  run_db_prep
  local secret
  for secret in entra-access-token pw-ko pw-krw pw-so pw-srw; do
    check "$secret absent de la ligne de commande" absent "$secret" "$box/psql.log"
    check "$secret absent du journal" absent "$secret" "$box/out.log"
  done
  # PostgreSQL quotes the failed ALTER ROLE, password included, in its context.
  check "contexte des erreurs masqué" equals "$(count '--set=SHOW_CONTEXT=never ' "$box/psql.log")" 2
}

db_prep_stops_at_the_first_failure() {
  run_db_prep PSQL_STATUS=3
  check "code non nul" [ "$?" -ne 0 ]
  check "un seul appel" equals "$(count '' "$box/psql.log")" 1
}

tests=(
  pki_creates_every_object_on_an_empty_cluster
  pki_second_run_changes_nothing
  pki_replaces_a_stale_copy_for_the_gateway
  pki_replaces_no_copy_when_a_certificate_cannot_be_read
  pki_creates_only_what_is_missing
  pki_stops_on_a_wrong_checksum
  pki_creates_nothing_when_the_api_refuses_to_answer
  token_is_written_and_never_shown
  token_failure_stops_the_job
  token_missing_from_the_answer_stops_the_job
  db_prep_refuses_an_empty_password
  db_prep_runs_both_scripts_in_a_single_transaction_each
  db_prep_shows_no_secret
  db_prep_stops_at_the_first_failure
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
