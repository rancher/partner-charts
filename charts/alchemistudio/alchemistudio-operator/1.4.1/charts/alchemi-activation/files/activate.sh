#!/bin/sh
# Alchemi activation hook (mode 2): get a trial for THIS cluster from the activation service
# and write the Secrets through the Kubernetes API. Needs only sh + curl + sed + base64.
# The registry token is never printed.
#
# env: EMAIL COMPANY DOMAIN SERVICE_URL CLIENT PULL_SECRET PULL_NAMESPACES (space separated)
#      LICENSE_SECRET LICENSE_NAMESPACE
#      KUBE_API / SA_DIR / WORK  (tests only; defaults = in-cluster)
set -eu
API="${KUBE_API:-https://kubernetes.default.svc}"
SA="${SA_DIR:-/var/run/secrets/kubernetes.io/serviceaccount}"
WORK="${WORK:-/tmp}"
TOKEN="$(cat "$SA/token")"
REL_NS="$(cat "$SA/namespace")"
ACT="$WORK/activation.yaml"
umask 077

k() { curl -sS --cacert "$SA/ca.crt" -H "Authorization: Bearer $TOKEN" "$@"; }
b64() { base64 | tr -d '\n'; }
jstr() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }   # JSON string body (no newlines in inputs)

# create, or replace when it exists. $1 ns  $2 name  $3 type  $4 data (JSON object body)
put_secret() {
  body="{\"apiVersion\":\"v1\",\"kind\":\"Secret\",\"metadata\":{\"name\":\"$2\",\"namespace\":\"$1\",\"labels\":{\"app.kubernetes.io/name\":\"alchemi-activation\"}},\"type\":\"$3\",\"data\":$4}"
  code="$(printf '%s' "$body" | k -o "$WORK/k.out" -w '%{http_code}' -X POST -H 'Content-Type: application/json' \
          --data-binary @- "$API/api/v1/namespaces/$1/secrets")"
  if [ "$code" = 409 ]; then
    code="$(printf '%s' "$body" | k -o "$WORK/k.out" -w '%{http_code}' -X PUT -H 'Content-Type: application/json' \
            --data-binary @- "$API/api/v1/namespaces/$1/secrets/$2")"
  fi
  case "$code" in 200|201) echo "  -> Secret $1/$2" ;;
    *) echo "ERROR: writing Secret $1/$2 failed (HTTP $code): $(head -c 300 "$WORK/k.out")"; exit 1 ;; esac
}

# 1. Already activated (re-install / upgrade)? keep that activation. The service answers a
#    second request for the same cluster with status "exists" and NO file, so the stored
#    Secret is the only copy: this step must run first and an "exists" answer must never
#    overwrite or delete it.
code="$(k -o "$WORK/existing.json" -w '%{http_code}' "$API/api/v1/namespaces/$REL_NS/secrets/alchemi-activation")"
if [ "$code" = 200 ]; then
  echo "This cluster is already activated (Secret $REL_NS/alchemi-activation) - keeping it."
  sed -n 's/.*"activation.yaml": *"\([^"]*\)".*/\1/p' "$WORK/existing.json" | head -1 | base64 -d > "$ACT"
else
  # 2. Ask the service for a trial for this cluster.
  CID="$(k "$API/api/v1/namespaces/kube-system" | sed -n 's/.*"uid": *"\([^"]*\)".*/\1/p' | head -1)"
  [ -n "$CID" ] || { echo "ERROR: cannot read the cluster id (namespace kube-system)"; exit 1; }
  echo "Requesting a trial activation for cluster ${CID%%-*}... as $EMAIL"
  req="{\"email\":\"$(jstr "$EMAIL")\",\"clusterId\":\"$CID\",\"company\":\"$(jstr "${COMPANY:-}")\",\"domain\":\"$(jstr "${DOMAIN:-}")\"}"
  code="$(printf '%s' "$req" | curl -sS -o "$WORK/resp" -D "$WORK/headers" -w '%{http_code}' -X POST \
          -H 'Content-Type: application/json' -H "X-Alchemi-Client: $CLIENT" -A "$CLIENT" \
          --data-binary @- "${SERVICE_URL%/}/v1/trial?format=yaml")" || { echo "ERROR: cannot reach ${SERVICE_URL}"; exit 1; }
  if [ "$code" != 200 ] || ! grep -qi '^content-type: *application/yaml' "$WORK/headers"; then
    msg="$(sed -n 's/.*"message": *"\([^"]*\)".*/\1/p' "$WORK/resp" | head -1)"
    echo "ERROR: the activation service did not issue a trial (HTTP $code): ${msg:-$(head -c 200 "$WORK/resp")}"
    if grep -q '"status": *"exists"' "$WORK/resp" || case "$msg" in *"already has a trial"*) true ;; *) false ;; esac; then
      echo "       This cluster already has a trial but its Secret $REL_NS/alchemi-activation is gone."
      echo "       Install with the activation file from the email instead: --set-file activation.activation=./alchemi-activation.yaml"
    fi
    exit 1
  fi
  mv "$WORK/resp" "$ACT"
  echo "Trial issued (15 days; registry access ends 3 days after the trial end; a copy is emailed to $EMAIL)."
fi

# 3. Parse (our activation file: one JSON-quoted value per line).
val() { sed -n "s/^$1: *\"\(.*\)\"[[:space:]]*\$/\1/p" "$ACT" | head -1; }
SERVER="$(val '  server')"; USER_="$(val '  username')"; PASS="$(val '  token')"; LIC="$(val license)"
[ -n "$SERVER" ] && [ -n "$USER_" ] && [ -n "$PASS" ] || { echo "ERROR: the activation has no registry access"; exit 1; }

# 4. Secrets.
put_secret "$REL_NS" alchemi-activation Opaque "{\"activation.yaml\":\"$(b64 < "$ACT")\"}"
AUTH="$(printf '%s:%s' "$USER_" "$PASS" | b64)"
DCJ="$(printf '{"auths":{"%s":{"username":"%s","password":"%s","auth":"%s"}}}' "$SERVER" "$USER_" "$PASS" "$AUTH" | b64)"
for ns in $PULL_NAMESPACES; do
  put_secret "$ns" "$PULL_SECRET" kubernetes.io/dockerconfigjson "{\".dockerconfigjson\":\"$DCJ\"}"
done
if [ -n "$LIC" ]; then
  put_secret "$LICENSE_NAMESPACE" "$LICENSE_SECRET" Opaque "{\"jwt\":\"$(printf '%s' "$LIC" | b64)\"}"
else
  echo "  (no license in the activation: the operator's built-in trial applies)"
fi
rm -f "$ACT" "$WORK/existing.json" "$WORK/k.out" "$WORK/headers" "$WORK/resp"
echo "Activation done: images from $SERVER as $USER_."
