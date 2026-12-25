#!/bin/sh
# Creates the PostgreSQL login of agentregistry and gives it its database. Safe
# to run again: each run resets the password.
# Needs the PG* connection variables, REGISTRY_PASSWORD, TOKEN_DIR and SQL_DIR.
set -eu

fail() {
  echo "Erreur : $1" >&2
  exit 1
}

# PostgreSQL would accept an empty password, and then refuse every connection.
[ -n "${REGISTRY_PASSWORD:-}" ] || fail "REGISTRY_PASSWORD est vide : aucun script exécuté."

PGPASSWORD="$(cat "$TOKEN_DIR/access-token")"
[ -n "$PGPASSWORD" ] || fail "le jeton d'accès est vide."
export PGPASSWORD

# The administrator of Azure is not a superuser. As in kagent-bootstrap, it is
# granted the role it creates, to manage later what that role owns.
export PGOPTIONS="-c createrole_self_grant=set,inherit"

echo "Rôle et droits agentregistry"
# SHOW_CONTEXT=never: the context of an error quotes the failed statement, and
# ALTER ROLE ... PASSWORD would show the password.
psql --no-psqlrc --set=ON_ERROR_STOP=1 --set=SHOW_CONTEXT=never --single-transaction \
  --command="\\getenv registry_password REGISTRY_PASSWORD" \
  --file="$SQL_DIR/registry-setup.sql"
echo "Base de données prête."
