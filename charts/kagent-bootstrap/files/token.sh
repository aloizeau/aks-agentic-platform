#!/bin/sh
# Exchanges the federated token of the pod for an Entra ID access token to
# PostgreSQL and writes it to $TOKEN_DIR/access-token, a volume in memory.
# The workload identity webhook sets the AZURE_* variables. Neither token is
# ever on a command line or in the output.
set -eu
umask 077

fail() {
  echo "Erreur : $1" >&2
  exit 1
}

answer="$TOKEN_DIR/answer.json"
trap 'rm -f "$answer"' EXIT

status=0
curl --fail-with-body --silent --show-error --retry 5 --max-time 60 \
  --output "$answer" \
  --data-urlencode "client_id=$AZURE_CLIENT_ID" \
  --data-urlencode "scope=https://ossrdbms-aad.database.windows.net/.default" \
  --data-urlencode "grant_type=client_credentials" \
  --data-urlencode "client_assertion_type=urn:ietf:params:oauth:client-assertion-type:jwt-bearer" \
  --data-urlencode "client_assertion@$AZURE_FEDERATED_TOKEN_FILE" \
  "${AZURE_AUTHORITY_HOST%/}/$AZURE_TENANT_ID/oauth2/v2.0/token" || status=$?
if [ "$status" -ne 0 ]; then
  # The error of Entra ID, which says what is wrong and holds no token.
  jq -r '.error_description // empty' "$answer" >&2 || true
  fail "Entra ID a refusé le jeton (curl : $status)."
fi

jq -e '.access_token | type == "string" and length > 0' "$answer" >/dev/null ||
  fail "réponse d'Entra ID sans jeton."
jq -j '.access_token' "$answer" >"$TOKEN_DIR/access-token"
echo "Jeton d'accès à PostgreSQL obtenu."
