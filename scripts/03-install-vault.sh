#!/usr/bin/env bash
# Install HashiCorp Vault (standalone Helm chart) for the demo.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT}/scripts/00-env.sh"

if ! command -v helm >/dev/null 2>&1; then
  echo "ERROR: helm not found in PATH" >&2
  exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
  echo "ERROR: jq not found in PATH" >&2
  exit 1
fi

echo "==> Adding HashiCorp Helm repo"
helm repo add hashicorp https://helm.releases.hashicorp.com >/dev/null 2>&1 || true
helm repo update hashicorp >/dev/null

echo "==> Installing Vault into namespace ${VAULT_NS}"
helm upgrade --install vault hashicorp/vault \
  --namespace "${VAULT_NS}" \
  --create-namespace \
  --values "${ROOT}/manifests/02-vault/vault-helm-values.yaml" \
  --timeout 5m
# Note: do not use --wait; Vault readiness stays false until initialized/unsealed.
echo "==> Exposing Vault via OpenShift Route"
if ! oc get route vault -n "${VAULT_NS}" >/dev/null 2>&1; then
  oc expose service vault -n "${VAULT_NS}"
fi

export VAULT_ADDR="http://$(oc get route vault -n "${VAULT_NS}" -o jsonpath='{.spec.host}')"
echo "VAULT_ADDR=${VAULT_ADDR}"

echo "==> Waiting for Vault container to run (readiness stays false until init/unseal)"
oc wait --for=jsonpath='{.status.phase}'=Running pod/vault-0 -n "${VAULT_NS}" --timeout=300s
# Container may be Running while readiness fails; ensure the vault process is up
for i in $(seq 1 60); do
  if oc exec -n "${VAULT_NS}" vault-0 -- vault status -format=json >/tmp/vault-status.json 2>/dev/null \
    || [[ -s /tmp/vault-status.json ]]; then
    break
  fi
  # vault status exits non-zero when sealed/uninitialized; still produces JSON
  if oc exec -n "${VAULT_NS}" vault-0 -- sh -c 'vault status -format=json || true' \
    | tee /tmp/vault-status.json | jq -e 'has("initialized")' >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

echo "==> Vault health (route may also work)"
curl -sf "${VAULT_ADDR}/v1/sys/health?standbyok=true&sealedcode=200&uninitcode=200" | jq || true

KEYS_FILE="${ROOT}/vault-keys.json"
if oc exec -n "${VAULT_NS}" vault-0 -- vault status -format=json 2>/dev/null | jq -e '.initialized == true' >/dev/null; then
  echo "Vault already initialized."
  if [[ ! -f "${KEYS_FILE}" ]]; then
    echo "WARNING: ${KEYS_FILE} missing. If this is a fresh cluster reuse, re-init is not possible." >&2
    echo "Set ROOT_TOKEN and UNSEAL_KEY manually if needed." >&2
  fi
else
  echo "==> Initializing Vault (demo: 1 share / 1 threshold)"
  oc exec -n "${VAULT_NS}" vault-0 -- \
    vault operator init -key-shares=1 -key-threshold=1 -format=json > "${KEYS_FILE}"
  chmod 600 "${KEYS_FILE}"
  echo "Saved unseal key + root token to ${KEYS_FILE} (gitignored)"
fi

if [[ -f "${KEYS_FILE}" ]]; then
  UNSEAL_KEY="$(jq -r '.unseal_keys_b64[0]' "${KEYS_FILE}")"
  ROOT_TOKEN="$(jq -r '.root_token' "${KEYS_FILE}")"
  export UNSEAL_KEY ROOT_TOKEN

  SEALED="$(curl -sf "${VAULT_ADDR}/v1/sys/health?standbyok=true&sealedcode=200" | jq -r '.sealed')"
  if [[ "${SEALED}" == "true" ]]; then
    echo "==> Unsealing Vault"
    oc exec -n "${VAULT_NS}" vault-0 -- vault operator unseal "${UNSEAL_KEY}" >/dev/null
  fi
fi

echo "Vault install complete."
echo "export VAULT_ADDR=${VAULT_ADDR}"
if [[ -f "${KEYS_FILE}" ]]; then
  echo "export ROOT_TOKEN=\$(jq -r .root_token ${KEYS_FILE})"
fi
