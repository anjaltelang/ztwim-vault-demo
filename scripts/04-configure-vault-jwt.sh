#!/usr/bin/env bash
# Configure Vault JWT auth against the ZTWIM OIDC discovery endpoint.
# Uses oc exec inside vault-0 (no local vault CLI required).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT}/scripts/00-env.sh"

if ! command -v jq >/dev/null 2>&1; then
  echo "ERROR: jq not found in PATH" >&2
  exit 1
fi

KEYS_FILE="${ROOT}/vault-keys.json"
export VAULT_ADDR="${VAULT_ADDR:-http://$(oc get route vault -n "${VAULT_NS}" -o jsonpath='{.spec.host}')}"

if [[ -z "${ROOT_TOKEN:-}" ]]; then
  if [[ -f "${KEYS_FILE}" ]]; then
    ROOT_TOKEN="$(jq -r '.root_token' "${KEYS_FILE}")"
  else
    echo "ERROR: set ROOT_TOKEN or provide ${KEYS_FILE}" >&2
    exit 1
  fi
fi

ROLE="${SECRET_PATH}-role"
POLICY="${SECRET_PATH}-policy"
BOUND_SUB="spiffe://${TRUST_DOMAIN}/ns/${DEMO_NS}/sa/${APP_NAME}"

echo "==> VAULT_ADDR=${VAULT_ADDR}"
echo "==> JWT issuer=${JWT_ISSUER}"
echo "==> Bound SPIFFE ID=${BOUND_SUB}"

mkdir -p "${ROOT}/rendered"
INGRESS_CA="${ROOT}/rendered/ingress-ca.pem"
POLICY_FILE="${ROOT}/rendered/${POLICY}.hcl"
ROLE_FILE="${ROOT}/rendered/${ROLE}.json"
SETUP_SCRIPT="${ROOT}/rendered/vault-setup.sh"

oc get configmap default-ingress-cert -n openshift-config-managed \
  -o jsonpath='{.data.ca-bundle\.crt}' > "${INGRESS_CA}"
if [[ ! -s "${INGRESS_CA}" ]]; then
  echo "ERROR: failed to read openshift-config-managed/default-ingress-cert" >&2
  exit 1
fi

cat > "${POLICY_FILE}" <<EOF
path "secret/${SECRET_PATH}" {
  capabilities = ["read"]
}
path "secret/data/${SECRET_PATH}" {
  capabilities = ["read"]
}
EOF

cat > "${ROLE_FILE}" <<EOF
{
  "role_type": "jwt",
  "user_claim": "sub",
  "bound_audiences": ["${AUDIENCE}"],
  "bound_claims_type": "glob",
  "bound_claims": {
    "sub": "${BOUND_SUB}"
  },
  "token_ttl": "1h",
  "token_policies": ["${POLICY}"]
}
EOF

# Run entirely inside the pod so @file and PEM quoting work
cat > "${SETUP_SCRIPT}" <<EOF
#!/bin/sh
set -eu
export VAULT_ADDR=http://127.0.0.1:8200
export VAULT_TOKEN='${ROOT_TOKEN}'

vault secrets enable -path=secret kv 2>/dev/null || true
vault kv put secret/${SECRET_PATH} message=hello-from-vault version=v0.1.0 demo=ztwim-vault
vault auth enable jwt 2>/dev/null || true

vault write auth/jwt/config \\
  oidc_discovery_url='${JWT_ISSUER}' \\
  oidc_discovery_ca_pem=@/tmp/ztwim-demo/ingress-ca.pem \\
  default_role='${ROLE}'

vault policy write '${POLICY}' /tmp/ztwim-demo/policy.hcl
vault write auth/jwt/role/'${ROLE}' @/tmp/ztwim-demo/role.json
vault read auth/jwt/role/'${ROLE}'
EOF

echo "==> Copying CA / policy / role / setup into vault-0"
oc exec -n "${VAULT_NS}" vault-0 -- mkdir -p /tmp/ztwim-demo
oc cp "${INGRESS_CA}" "${VAULT_NS}/vault-0:/tmp/ztwim-demo/ingress-ca.pem"
oc cp "${POLICY_FILE}" "${VAULT_NS}/vault-0:/tmp/ztwim-demo/policy.hcl"
oc cp "${ROLE_FILE}" "${VAULT_NS}/vault-0:/tmp/ztwim-demo/role.json"
oc cp "${SETUP_SCRIPT}" "${VAULT_NS}/vault-0:/tmp/ztwim-demo/setup.sh"

echo "==> Running Vault JWT setup inside vault-0"
oc exec -n "${VAULT_NS}" vault-0 -- sh /tmp/ztwim-demo/setup.sh

echo "==> Verifying OIDC discovery (from workstation, using ingress CA)"
curl -sf --cacert "${INGRESS_CA}" "${JWT_ISSUER}/.well-known/openid-configuration" | jq '{issuer, jwks_uri}'

echo "Vault JWT configuration complete."
