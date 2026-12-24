#!/bin/sh
# Creates the PostgreSQL roles, logins and schemas of kagent and Substrate with
# their own setup scripts. Safe to run again: each run resets the passwords.
# Needs the PG* connection variables, the four passwords, TOKEN_DIR and SQL_DIR.
set -eu

fail() {
  echo "Erreur : $1" >&2
  exit 1
}

# The SQL scripts remove the password of a login when they get an empty one.
for name in KAGENT_OWNER_PASSWORD KAGENT_READWRITE_PASSWORD SUBSTRATE_OWNER_PASSWORD SUBSTRATE_READWRITE_PASSWORD; do
  eval "value=\${$name:-}"
  [ -n "$value" ] || fail "$name est vide : aucun script exécuté."
done

PGPASSWORD="$(cat "$TOKEN_DIR/access-token")"
[ -n "$PGPASSWORD" ] || fail "le jeton d'accès est vide."
export PGPASSWORD

# The administrator of Azure is not a superuser. Since PostgreSQL 16 it must be
# granted the roles it creates to create a schema they own.
export PGOPTIONS="-c createrole_self_grant=set,inherit"

run_setup() { # schema and prefix of the names, prefix of the environment variables
  echo "Rôles et schéma $1"
  # SHOW_CONTEXT=never: the context of an error quotes the failed statement,
  # and ALTER ROLE ... PASSWORD would show the password.
  psql --no-psqlrc --set=ON_ERROR_STOP=1 --set=SHOW_CONTEXT=never --single-transaction \
    --set="$1_schema=$1" \
    --set="$1_owner_role=$1_owner" \
    --set="$1_owner_user=$1_owner_user" \
    --set="$1_readwrite_role=$1_readwrite" \
    --set="$1_readwrite_user=$1_readwrite_user" \
    --command="\\getenv $1_owner_password $2_OWNER_PASSWORD" \
    --command="\\getenv $1_readwrite_password $2_READWRITE_PASSWORD" \
    --file="$SQL_DIR/$1-setup.sql"
}

run_setup kagent KAGENT
run_setup substrate SUBSTRATE
echo "Base de données prête."
