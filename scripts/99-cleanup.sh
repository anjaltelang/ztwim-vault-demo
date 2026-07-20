#!/usr/bin/env bash
# Tear down ZTWIM + Vault demo resources.
#
# Flags (env):
#   REMOVE_DEMO=true|false          default true  — demo ns + ClusterSPIFFEID
#   REMOVE_VAULT=true|false         default true  — Helm Vault + ns
#   REMOVE_ZTWIM=true|false         default true  — ZTWIM operand CRs (+ SPIRE PVCs)
#   REMOVE_OPERATOR=true|false      default false — ZTWIM OLM subscription/CSV/ns
#   REMOVE_WEB_TERMINAL=true|false  default false — Web Terminal subscription
#   REMOVE_GUIDE_BUNDLE=true|false  default false — guide ConfigMap namespace
#   FORCE_NAMESPACE_DELETE=true|false default false — oc delete ns --wait=false + warn
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT}/scripts/00-env.sh"

REMOVE_DEMO="${REMOVE_DEMO:-true}"
REMOVE_VAULT="${REMOVE_VAULT:-true}"
REMOVE_ZTWIM="${REMOVE_ZTWIM:-true}"
REMOVE_OPERATOR="${REMOVE_OPERATOR:-false}"
REMOVE_WEB_TERMINAL="${REMOVE_WEB_TERMINAL:-false}"
REMOVE_GUIDE_BUNDLE="${REMOVE_GUIDE_BUNDLE:-false}"
FORCE_NAMESPACE_DELETE="${FORCE_NAMESPACE_DELETE:-false}"
GUIDE_NS="${GUIDE_NS:-ztwim-vault-demo-guide}"

delete_ns() {
  local ns="$1"
  if ! oc get ns "${ns}" >/dev/null 2>&1; then
    return 0
  fi
  if [[ "${FORCE_NAMESPACE_DELETE}" == "true" ]]; then
    oc delete namespace "${ns}" --wait=false --ignore-not-found
  else
    oc delete namespace "${ns}" --ignore-not-found --timeout=120s || \
      oc delete namespace "${ns}" --wait=false --ignore-not-found
  fi
}

echo "Cleanup plan:"
echo "  REMOVE_DEMO=${REMOVE_DEMO}"
echo "  REMOVE_VAULT=${REMOVE_VAULT}"
echo "  REMOVE_ZTWIM=${REMOVE_ZTWIM}"
echo "  REMOVE_OPERATOR=${REMOVE_OPERATOR}"
echo "  REMOVE_WEB_TERMINAL=${REMOVE_WEB_TERMINAL}"
echo "  REMOVE_GUIDE_BUNDLE=${REMOVE_GUIDE_BUNDLE}"

if [[ "${REMOVE_DEMO}" == "true" ]]; then
  echo "==> Deleting demo workload + ClusterSPIFFEID"
  oc delete -f "${ROOT}/manifests/03-demo/client.yaml" --ignore-not-found --wait=false || true
  oc delete -f "${ROOT}/manifests/03-demo/clusterspiffeid.yaml" --ignore-not-found || true
  oc delete clusterspiffeid ztwim-vault-demo-clients --ignore-not-found || true
  delete_ns "${DEMO_NS}"
fi

if [[ "${REMOVE_VAULT}" == "true" ]]; then
  echo "==> Uninstalling Vault"
  if command -v helm >/dev/null 2>&1; then
    helm uninstall vault -n "${VAULT_NS}" 2>/dev/null || true
  fi
  oc delete route vault -n "${VAULT_NS}" --ignore-not-found || true
  oc delete pvc -n "${VAULT_NS}" --all --ignore-not-found || true
  oc delete all,secret,configmap,serviceaccount,role,rolebinding -n "${VAULT_NS}" --all --ignore-not-found 2>/dev/null || true
  delete_ns "${VAULT_NS}"
  rm -f "${ROOT}/vault-keys.json"
fi

if [[ "${REMOVE_ZTWIM}" == "true" ]]; then
  echo "==> Deleting ZTWIM operands (reverse order)"
  oc delete SpireOIDCDiscoveryProvider cluster --ignore-not-found || true
  oc delete SpiffeCSIDriver cluster --ignore-not-found || true
  oc delete SpireAgent cluster --ignore-not-found || true
  # SpireServer owns PVC; delete CR then PVCs
  oc delete SpireServer cluster --ignore-not-found || true
  oc delete ZeroTrustWorkloadIdentityManager cluster --ignore-not-found || true
  echo "==> Removing SPIRE PVCs in ${ZTWIM_NS}"
  oc delete pvc -n "${ZTWIM_NS}" --all --ignore-not-found || true
fi

if [[ "${REMOVE_OPERATOR}" == "true" ]]; then
  echo "==> Removing ZTWIM Operator (OLM)"
  oc delete -f "${ROOT}/manifests/00-operator/subscription.yaml" --ignore-not-found || true
  oc delete csv -n "${ZTWIM_NS}" --all --ignore-not-found || true
  oc delete -f "${ROOT}/manifests/00-operator/operatorgroup.yaml" --ignore-not-found || true
  # Leave namespace until pods/CRs gone
  oc delete all -n "${ZTWIM_NS}" --all --ignore-not-found 2>/dev/null || true
  delete_ns "${ZTWIM_NS}"
fi

if [[ "${REMOVE_WEB_TERMINAL}" == "true" ]]; then
  echo "==> Removing Web Terminal Operator subscription"
  oc delete -f "${ROOT}/manifests/00-web-terminal/subscription.yaml" --ignore-not-found || true
  oc delete csv -n openshift-operators -l operators.coreos.com/web-terminal.openshift-operators --ignore-not-found 2>/dev/null || true
  oc get csv -n openshift-operators 2>/dev/null | awk '/web-terminal/{print $1}' | while read -r csv; do
    [[ -n "${csv}" ]] && oc delete csv -n openshift-operators "${csv}" --ignore-not-found || true
  done
  echo "  Note: DevWorkspace Operator may remain if other consumers need it."
fi

if [[ "${REMOVE_GUIDE_BUNDLE}" == "true" ]]; then
  echo "==> Removing guide bundle namespace ${GUIDE_NS}"
  delete_ns "${GUIDE_NS}"
fi

rm -rf "${ROOT}/rendered"
echo ""
echo "Cleanup complete."
echo "Remaining related resources (if any):"
oc get ns "${DEMO_NS}" "${VAULT_NS}" "${ZTWIM_NS}" "${GUIDE_NS}" 2>/dev/null || true
oc get SpireServer,SpireAgent,SpiffeCSIDriver,SpireOIDCDiscoveryProvider,ZeroTrustWorkloadIdentityManager cluster 2>/dev/null || true
