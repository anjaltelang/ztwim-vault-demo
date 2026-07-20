#!/usr/bin/env bash
# Install Zero Trust Workload Identity Manager Operator via OLM.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT}/scripts/00-env.sh"

echo "==> Applying Operator namespace, OperatorGroup, Subscription"
oc apply -f "${ROOT}/manifests/00-operator/namespace.yaml"
oc apply -f "${ROOT}/manifests/00-operator/operatorgroup.yaml"
oc apply -f "${ROOT}/manifests/00-operator/subscription.yaml"

echo "==> Waiting for CSV to succeed (up to 5 minutes)"
for i in $(seq 1 60); do
  PHASE="$(oc get csv -n "${ZTWIM_NS}" -o jsonpath='{.items[0].status.phase}' 2>/dev/null || true)"
  if [[ "${PHASE}" == "Succeeded" ]]; then
    oc get csv -n "${ZTWIM_NS}"
    break
  fi
  if [[ "${i}" -eq 60 ]]; then
    echo "ERROR: Operator CSV did not succeed. Current status:" >&2
    oc get csv -n "${ZTWIM_NS}" || true
    oc get pods -n "${ZTWIM_NS}" || true
    exit 1
  fi
  sleep 5
done

echo "==> Waiting for controller manager deployment"
oc wait --for=condition=Available deployment \
  -l name=zero-trust-workload-identity-manager \
  -n "${ZTWIM_NS}" --timeout=300s

oc get deployment -l name=zero-trust-workload-identity-manager -n "${ZTWIM_NS}"
echo "Operator install complete."
