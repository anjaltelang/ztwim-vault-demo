#!/usr/bin/env bash
# Deploy demo namespace, ClusterSPIFFEID, and vault-client workload.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT}/scripts/00-env.sh"

echo "==> Deploying demo namespace + ClusterSPIFFEID + vault-client (CSI + SPIFFE Helper)"
oc apply -f "${ROOT}/manifests/03-demo/namespace.yaml"
oc apply -f "${ROOT}/manifests/03-demo/clusterspiffeid.yaml"
oc apply -f "${ROOT}/manifests/03-demo/client.yaml"

echo "==> Waiting for vault-client rollout (ready when Helper has written JWT)"
oc rollout status deployment/vault-client -n "${DEMO_NS}" --timeout=300s

echo "==> Checking ClusterSPIFFEID status"
oc get clusterspiffeid ztwim-vault-demo-clients -o yaml | sed -n '/status:/,$p' || true

POD="$(oc get pod -n "${DEMO_NS}" -l app=vault-client -o jsonpath='{.items[0].metadata.name}')"
echo "==> Confirming CSI socket + Helper SVID files"
oc exec -n "${DEMO_NS}" "${POD}" -c spiffe-helper -- ls -la /spiffe-workload-api /svids

echo "Demo workload ready: ${DEMO_NS}/${POD}"
