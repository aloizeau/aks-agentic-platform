#!/usr/bin/env bash
# Runs db-prep.sh outside a cluster: a fake psql comes first on PATH and logs its
# calls. token.sh is the one of kagent-bootstrap, whose tests cover it.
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

setup() {
  box="$root/$1"
  failed=0
  mkdir -p "$box/bin" "$box/token"
  : >"$box/psql.log"
  : >"$box/out.log"
  printf 'entra-access-token' >"$box/token/access-token"

  # Logs its arguments and, apart, the environment the script gives it.
  cat >"$box/bin/psql" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >>"$BOX/psql.log"
echo "$PGPASSWORD|$PGOPTIONS|$PGUSER|$PGDATABASE|$PGSSLMODE" >>"$BOX/psql.env"
exit "${PSQL_STATUS:-0}"
FAKE
  chmod +x "$box/bin/psql"
}

run_db_prep() {
  env BOX="$box" PATH="$box/bin:$PATH" TOKEN_DIR="$box/token" SQL_DIR="$chart/files" \
    PGHOST=pg.example PGUSER=id-db-prep PGDATABASE=agentregistry PGSSLMODE=require \
    REGISTRY_PASSWORD=pw-registry \
    "$@" sh "$chart/files/db-prep.sh" >"$box/out.log" 2>&1
}

token_script_is_the_one_of_kagent_bootstrap() {
  check "fichiers identiques" cmp "$chart/files/token.sh" "$chart/../kagent-bootstrap/files/token.sh"
}

db_prep_refuses_an_empty_password() {
  run_db_prep REGISTRY_PASSWORD=
  check "code non nul" [ "$?" -ne 0 ]
  check "variable nommée" grep -qF "REGISTRY_PASSWORD est vide" "$box/out.log"
  check "psql jamais appelé" equals "$(count '' "$box/psql.log")" 0
}

db_prep_refuses_an_empty_token() {
  : >"$box/token/access-token"
  run_db_prep
  check "code non nul" [ "$?" -ne 0 ]
  check "cause affichée" grep -qF "le jeton d'accès est vide" "$box/out.log"
  check "psql jamais appelé" equals "$(count '' "$box/psql.log")" 0
}

db_prep_runs_the_setup_in_one_transaction() {
  run_db_prep
  check "code de sortie" equals "$?" 0
  check "un appel" equals "$(count '' "$box/psql.log")" 1
  check "une transaction, arrêt à la première erreur" equals \
    "$(count '--set=ON_ERROR_STOP=1 .*--single-transaction ' "$box/psql.log")" 1
  check "mot de passe par l'environnement" grep -qF -- '\getenv registry_password REGISTRY_PASSWORD' "$box/psql.log"
  check "script SQL" grep -qF -- "--file=$chart/files/registry-setup.sql" "$box/psql.log"
  check "connexion" equals "$(cat "$box/psql.env")" \
    'entra-access-token|-c createrole_self_grant=set,inherit|id-db-prep|agentregistry|require'
}

db_prep_shows_no_secret() {
  run_db_prep
  local secret
  for secret in entra-access-token pw-registry; do
    check "$secret absent de la ligne de commande" absent "$secret" "$box/psql.log"
    check "$secret absent du journal" absent "$secret" "$box/out.log"
  done
  check "contexte des erreurs masqué" equals "$(count '--set=SHOW_CONTEXT=never ' "$box/psql.log")" 1
}

db_prep_reports_a_failure() {
  run_db_prep PSQL_STATUS=3
  check "code non nul" [ "$?" -ne 0 ]
  check "pas de message de succès" absent "prête" "$box/out.log"
}

# The SQL as text: no PostgreSQL here.
setup_sql_can_run_again() {
  local sql="$box/setup.sql"
  grep -v '^ *--' "$chart/files/registry-setup.sql" | tr -s ' \n' ' ' >"$sql"
  # Least privilege: these attributes and this grant, nothing else.
  check "rôle créé seulement s'il manque, sans autre attribut" grep -qE \
    "'CREATE ROLE agentregistry LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE' WHERE NOT EXISTS \(SELECT FROM pg_roles WHERE rolname = 'agentregistry'\) .gexec" "$sql"
  check "mot de passe et limite à chaque passage" grep -qF \
    "ALTER ROLE agentregistry LOGIN PASSWORD :'registry_password' CONNECTION LIMIT 10;" "$sql"
  check "un seul CREATE ROLE" equals "$(grep -oiE '\bcreate +(role|user|group)\b' "$sql" | wc -l)" 1
  check "un seul ALTER" equals "$(grep -oiE '\balter\b' "$sql" | wc -l)" 1
  check "un seul GRANT" equals "$(grep -oiE '\bgrant\b' "$sql" | wc -l)" 1
  check "droits sur la base" grep -qF "GRANT CONNECT, CREATE ON DATABASE agentregistry TO agentregistry;" "$sql"
  # A GRANT without the right to grant is only a warning.
  check "droits vérifiés" grep -qF "has_database_privilege('agentregistry', 'agentregistry', 'CREATE')" "$sql"
}

tests=(
  token_script_is_the_one_of_kagent_bootstrap
  db_prep_refuses_an_empty_password
  db_prep_refuses_an_empty_token
  db_prep_runs_the_setup_in_one_transaction
  db_prep_shows_no_secret
  db_prep_reports_a_failure
  setup_sql_can_run_again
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
