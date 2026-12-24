#!/bin/sh
# Creates the certificate authorities, the token signing key and the two copies
# of certificates that Agent Substrate expects, each only when it is missing:
# replacing a pool invalidates every certificate issued from it. One exception:
# the copy that agentgateway reads is replaced when it differs from its pool.
# Needs KUBECTL_ATE_URL, KUBECTL_ATE_SHA256 and WORK_DIR.
set -eu

fail() {
  echo "Erreur : $1" >&2
  exit 1
}

# Prints the object when it exists, nothing when it is missing. Any other answer
# is an error and stops the script: call it in a plain assignment, never in a
# condition, where "set -e" would not see the failure.
find_object() { # kind, namespace, name
  kubectl get "$1" "$3" --namespace "$2" --ignore-not-found --output name
}

ensure_ca_pool() { # namespace, name
  found="$(find_object secret "$1" "$2")"
  if [ -n "$found" ]; then
    echo "$1/$2 : déjà présent, conservé."
    return
  fi
  kubectl ate admin make-ca-pool --name "$2" --secret-namespace "$1" --ca-id 1 --key-type ECDSAP384
}

ensure_jwt_pool() { # namespace, name
  found="$(find_object secret "$1" "$2")"
  if [ -n "$found" ]; then
    echo "$1/$2 : déjà présent, conservé."
    return
  fi
  kubectl ate admin make-jwt-pool --name "$2" --secret-namespace "$1"
}

# Writes the certificate of a pool, never its key, to $WORK_DIR/ca.crt.
read_ca_certificate() { # namespace, pool
  kubectl get secret "$2" --namespace "$1" --output 'jsonpath={.data.tls\.crt}' >"$WORK_DIR/ca.b64"
  base64 -d "$WORK_DIR/ca.b64" >"$WORK_DIR/ca.crt"
  grep -q 'BEGIN CERTIFICATE' "$WORK_DIR/ca.crt" || fail "$1/$2 ne contient pas de certificat."
}

echo "Téléchargement de $KUBECTL_ATE_URL"
curl --fail --silent --show-error --location --retry 5 --max-time 300 \
  --output "$WORK_DIR/kubectl-ate" "$KUBECTL_ATE_URL"
checksum="$(sha256sum "$WORK_DIR/kubectl-ate" | cut -d' ' -f1)"
[ "$checksum" = "$KUBECTL_ATE_SHA256" ] || fail "empreinte inattendue pour kubectl-ate : $checksum"
chmod 0500 "$WORK_DIR/kubectl-ate"
# kubectl finds its plugins on PATH.
PATH="$WORK_DIR:$PATH"
export PATH

ensure_jwt_pool ate-system actor-id-jwt-pool
ensure_ca_pool ate-system actor-id-ca-pool
ensure_ca_pool ate-system egress-mitm-ca-pool
ensure_ca_pool podcertificate-controller-system service-dns-ca-pool
ensure_ca_pool podcertificate-controller-system pod-identity-ca-pool
ensure_ca_pool podcertificate-controller-system postgres-ca-pool

# Read by the egress gateway of Substrate.
found="$(find_object secret ate-system actor-id-ca-certs)"
if [ -n "$found" ]; then
  echo "ate-system/actor-id-ca-certs : déjà présent, conservé."
else
  read_ca_certificate ate-system actor-id-ca-pool
  kubectl create secret generic actor-id-ca-certs --namespace ate-system --from-file=ca.crt="$WORK_DIR/ca.crt"
fi

# Read by agentgateway, to fetch the signing keys of the agents over TLS. Its
# namespace outlives the one of the pool: after a new installation, the copy is
# that of the old authority. As in find_object, the reads are plain assignments.
found="$(find_object configmap agentgateway-system substrate-service-dns-ca)"
read_ca_certificate podcertificate-controller-system service-dns-ca-pool
if [ -z "$found" ]; then
  kubectl create configmap substrate-service-dns-ca --namespace agentgateway-system --from-file=ca.crt="$WORK_DIR/ca.crt"
else
  copy="$(kubectl get configmap substrate-service-dns-ca --namespace agentgateway-system --output 'jsonpath={.data.ca\.crt}')"
  current="$(cat "$WORK_DIR/ca.crt")"
  if [ "$copy" = "$current" ]; then
    echo "agentgateway-system/substrate-service-dns-ca : à jour, conservé."
  else
    kubectl create configmap substrate-service-dns-ca --namespace agentgateway-system --from-file=ca.crt="$WORK_DIR/ca.crt" \
      --dry-run=client --output yaml >"$WORK_DIR/copy.yaml"
    kubectl replace --namespace agentgateway-system --filename "$WORK_DIR/copy.yaml"
    echo "agentgateway-system/substrate-service-dns-ca : remplacé, l'autorité a changé."
  fi
fi

echo "Autorités prêtes."
