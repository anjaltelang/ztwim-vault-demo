#!/usr/bin/env bash
# Source this file:  source scripts/00-env.sh
# Detects cluster apps domain, storage class, and exports demo variables.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if ! command -v oc >/dev/null 2>&1; then
  echo "ERROR: oc CLI not found in PATH" >&2
  return 1 2>/dev/null || exit 1
fi

if ! oc whoami >/dev/null 2>&1; then
  echo "ERROR: not logged into an OpenShift cluster (oc whoami failed)" >&2
  return 1 2>/dev/null || exit 1
fi

# Apps domain: console URL host without the leading console label
if [[ -z "${TRUST_DOMAIN:-}" ]]; then
  CONSOLE_URL="$(oc get console cluster -o jsonpath='{.status.consoleURL}' 2>/dev/null || true)"
  if [[ -n "${CONSOLE_URL}" ]]; then
    # https://console-openshift-console.apps.example.com -> apps.example.com
    TRUST_DOMAIN="$(echo "${CONSOLE_URL}" | sed -E 's|^https?://[^.]+\.||')"
  else
    TRUST_DOMAIN="$(oc get ingresses.config.openshift.io cluster -o jsonpath='{.spec.domain}')"
  fi
fi

if [[ -z "${TRUST_DOMAIN}" ]]; then
  echo "ERROR: could not detect TRUST_DOMAIN; export TRUST_DOMAIN=apps.<cluster>" >&2
  return 1 2>/dev/null || exit 1
fi

CLUSTER_NAME="${CLUSTER_NAME:-$(oc config current-context 2>/dev/null | tr ':/@' '---' | cut -c1-63)}"
CLUSTER_NAME="${CLUSTER_NAME:-demo-cluster}"

if [[ -z "${STORAGE_CLASS:-}" ]]; then
  STORAGE_CLASS="$(oc get storageclass -o jsonpath='{.items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")].metadata.name}' 2>/dev/null | awk '{print $1}')"
fi
if [[ -z "${STORAGE_CLASS}" ]]; then
  STORAGE_CLASS="$(oc get storageclass -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
fi
if [[ -z "${STORAGE_CLASS}" ]]; then
  echo "ERROR: no StorageClass found; export STORAGE_CLASS=<name>" >&2
  return 1 2>/dev/null || exit 1
fi

ZTWIM_NS="${ZTWIM_NS:-zero-trust-workload-identity-manager}"
VAULT_NS="${VAULT_NS:-vault}"
DEMO_NS="${DEMO_NS:-ztwim-vault-demo}"
APP_NAME="${APP_NAME:-vault-client}"
AUDIENCE="${AUDIENCE:-vault}"
SECRET_PATH="${SECRET_PATH:-ztwim}"
JWT_ISSUER="https://oidc-discovery.${TRUST_DOMAIN}"

export ROOT TRUST_DOMAIN CLUSTER_NAME STORAGE_CLASS
export ZTWIM_NS VAULT_NS DEMO_NS APP_NAME AUDIENCE SECRET_PATH JWT_ISSUER

mkdir -p "${ROOT}/rendered"

cat <<EOF
=== ZTWIM + Vault demo environment ===
TRUST_DOMAIN   = ${TRUST_DOMAIN}
CLUSTER_NAME   = ${CLUSTER_NAME}
STORAGE_CLASS  = ${STORAGE_CLASS}
JWT_ISSUER     = ${JWT_ISSUER}
ZTWIM_NS       = ${ZTWIM_NS}
VAULT_NS       = ${VAULT_NS}
DEMO_NS        = ${DEMO_NS}
APP_NAME       = ${APP_NAME}
AUDIENCE       = ${AUDIENCE}
SECRET_PATH    = ${SECRET_PATH}
======================================
EOF
