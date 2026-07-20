#!/usr/bin/env bash
# End-to-end verification using SPIFFE Helper-issued JWT file (not spire-agent CLI).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT}/scripts/00-env.sh"

export VAULT_ADDR="${VAULT_ADDR:-http://$(oc get route vault -n "${VAULT_NS}" -o jsonpath='{.spec.host}')}"
ROLE="${SECRET_PATH}-role"
BOUND_SUB="spiffe://${TRUST_DOMAIN}/ns/${DEMO_NS}/sa/${APP_NAME}"
JWT_FILE=/svids/jwt_vault.token

POD="$(oc get pod -n "${DEMO_NS}" -l app=vault-client -o jsonpath='{.items[0].metadata.name}')"
if [[ -z "${POD}" ]]; then
  echo "ERROR: vault-client pod not found in ${DEMO_NS}" >&2
  exit 1
fi

echo "==> Waiting for vault-client readiness (Helper must have written JWT)"
oc wait --for=condition=Ready "pod/${POD}" -n "${DEMO_NS}" --timeout=180s

echo "==> Pod components (CSI socket + SPIFFE Helper + app)"
oc get pod "${POD}" -n "${DEMO_NS}" -o jsonpath='{range .spec.containers[*]}{.name}{" image="}{.image}{"\n"}{end}'
oc exec -n "${DEMO_NS}" "${POD}" -c spiffe-helper -- ls -la /spiffe-workload-api /svids

echo "==> Reading JWT SVID written by SPIFFE Helper (${JWT_FILE})"
# Helper stores JWT as base64; fall back to raw JWT if already decoded
RAW="$(oc exec -n "${DEMO_NS}" "${POD}" -c client -- cat "${JWT_FILE}")"
if IDENTITY_TOKEN="$(printf '%s' "${RAW}" | base64 -d 2>/dev/null)" && [[ "${IDENTITY_TOKEN}" == eyJ* ]]; then
  echo "Decoded base64 JWT from helper file"
elif [[ "${RAW}" == eyJ* ]]; then
  IDENTITY_TOKEN="${RAW}"
  echo "JWT file already contained a raw token"
else
  # macOS base64 -D / try inside pod
  IDENTITY_TOKEN="$(oc exec -n "${DEMO_NS}" "${POD}" -c client -- sh -c "base64 -d < ${JWT_FILE} 2>/dev/null || base64 --decode < ${JWT_FILE}")"
fi
if [[ -z "${IDENTITY_TOKEN}" || "${IDENTITY_TOKEN}" != eyJ* ]]; then
  echo "ERROR: could not parse JWT from ${JWT_FILE}" >&2
  echo "File (first 120 chars): ${RAW:0:120}" >&2
  exit 1
fi

decode_jwt_payload() {
  local token="$1"
  local payload pad
  payload="$(echo "${token}" | cut -d. -f2 | tr '_-' '/+')"
  pad=$(( (4 - ${#payload} % 4) % 4 ))
  payload="${payload}$(printf '=%.0s' $(seq 1 ${pad} 2>/dev/null) || true)"
  echo "${payload}" | base64 -d 2>/dev/null
}

read_jwt_from_pod() {
  RAW="$(oc exec -n "${DEMO_NS}" "${POD}" -c client -- cat "${JWT_FILE}")"
  if IDENTITY_TOKEN="$(printf '%s' "${RAW}" | base64 -d 2>/dev/null)" && [[ "${IDENTITY_TOKEN}" == eyJ* ]]; then
    return 0
  elif [[ "${RAW}" == eyJ* ]]; then
    IDENTITY_TOKEN="${RAW}"
    return 0
  fi
  IDENTITY_TOKEN="$(oc exec -n "${DEMO_NS}" "${POD}" -c client -- sh -c "base64 -d < ${JWT_FILE} 2>/dev/null || base64 --decode < ${JWT_FILE}")"
}

jwt_seconds_remaining() {
  local exp now
  exp="$(decode_jwt_payload "${IDENTITY_TOKEN}" | jq -r '.exp // empty')"
  now="$(date +%s)"
  if [[ -z "${exp}" || "${exp}" == "null" ]]; then
    echo "0"
    return
  fi
  echo $(( exp - now ))
}

echo "==> JWT claims (decoded payload, no verify)"
decode_jwt_payload "${IDENTITY_TOKEN}" | jq . || echo "(install jq for decoded claims)"
echo "==> Expected sub: ${BOUND_SUB}"

# ClusterSPIFFEID jwtTtl is 10m; Helper renews the file, but a stale
# token after a long pause will fail Vault login with "token is expired".
REMAINING="$(jwt_seconds_remaining)"
if [[ "${REMAINING}" -lt 30 ]]; then
  echo "==> JWT expires in ${REMAINING}s (or already expired); waiting up to 90s for SPIFFE Helper renewal..."
  for _ in $(seq 1 18); do
    sleep 5
    read_jwt_from_pod || true
    REMAINING="$(jwt_seconds_remaining)"
    if [[ "${REMAINING}" -ge 30 ]]; then
      echo "Got renewed JWT (${REMAINING}s remaining)"
      decode_jwt_payload "${IDENTITY_TOKEN}" | jq '{iss, sub, aud, exp, iat}'
      break
    fi
    echo "  still ${REMAINING}s remaining..."
  done
fi
REMAINING="$(jwt_seconds_remaining)"
if [[ "${REMAINING}" -lt 30 ]]; then
  cat >&2 <<EOF
ERROR: JWT-SVID is expired or about to expire (${REMAINING}s left).
ClusterSPIFFEID jwtTtl is short (10m); SPIFFE Helper should renew /svids/jwt_vault.token.
Fix: restart the demo pod so Helper fetches a fresh JWT, then re-run verify:

  oc delete pod -n ${DEMO_NS} -l app=vault-client
  oc wait --for=condition=Ready pod -l app=vault-client -n ${DEMO_NS} --timeout=180s
  bash scripts/06-verify.sh
EOF
  exit 1
fi

echo "==> Logging into Vault with JWT role ${ROLE}"
LOGIN="$(curl -sS --request POST \
  --data "{\"jwt\":\"${IDENTITY_TOKEN}\",\"role\":\"${ROLE}\"}" \
  "${VAULT_ADDR}/v1/auth/jwt/login")"
CLIENT_TOKEN="$(echo "${LOGIN}" | jq -r '.auth.client_token // empty')"
if [[ -z "${CLIENT_TOKEN}" || "${CLIENT_TOKEN}" == "null" ]]; then
  echo "ERROR: Vault JWT login failed:" >&2
  echo "${LOGIN}" | jq . >&2 || echo "${LOGIN}" >&2
  if echo "${LOGIN}" | jq -e '.errors[]? | select(test("expired";"i"))' >/dev/null 2>&1; then
    cat >&2 <<EOF

Hint: JWT expired. Restart the demo pod and re-run verify:
  oc delete pod -n ${DEMO_NS} -l app=vault-client
  bash scripts/06-verify.sh
EOF
  fi
  exit 1
fi
echo "Vault client token acquired (policies: $(echo "${LOGIN}" | jq -c '.auth.policies'))"

echo "==> Reading secret/${SECRET_PATH}"
SECRET="$(curl -sf -H "X-Vault-Token: ${CLIENT_TOKEN}" \
  "${VAULT_ADDR}/v1/secret/${SECRET_PATH}")"
echo "${SECRET}" | jq .

MSG="$(echo "${SECRET}" | jq -r '.data.message // .data.data.message // empty')"
if [[ "${MSG}" != "hello-from-vault" ]]; then
  echo "ERROR: unexpected secret payload" >&2
  exit 1
fi

cat <<EOF

========================================
 SUCCESS
 SPIFFE Helper (ZTWIM 1.1) fetched a
 JWT-SVID via CSI → node SPIRE agent,
 wrote it to ${JWT_FILE}, and Vault
 accepted it for secret/${SECRET_PATH}.
 No static Vault credentials in the pod.
========================================
EOF
