#!/usr/bin/env bash
# Deploy ZTWIM operands in the required order.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT}/scripts/00-env.sh"

render() {
  local src="$1"
  local dst="$2"
  if command -v envsubst >/dev/null 2>&1; then
    envsubst < "${src}" > "${dst}"
  else
    # Web Terminal / minimal images may lack gettext
    sed \
      -e "s|\${TRUST_DOMAIN}|${TRUST_DOMAIN}|g" \
      -e "s|\${CLUSTER_NAME}|${CLUSTER_NAME}|g" \
      -e "s|\${STORAGE_CLASS}|${STORAGE_CLASS}|g" \
      "${src}" > "${dst}"
  fi
  echo "  rendered $(basename "${dst}")"
}

echo "==> Rendering ZTWIM CRs into rendered/"
render "${ROOT}/manifests/01-ztwim/zerotrust.yaml.tpl" \
  "${ROOT}/rendered/zerotrust.yaml"
render "${ROOT}/manifests/01-ztwim/spire-server.yaml.tpl" \
  "${ROOT}/rendered/spire-server.yaml"
render "${ROOT}/manifests/01-ztwim/oidc-discovery-provider.yaml.tpl" \
  "${ROOT}/rendered/oidc-discovery-provider.yaml"

cp "${ROOT}/manifests/01-ztwim/spire-agent.yaml" "${ROOT}/rendered/spire-agent.yaml"
cp "${ROOT}/manifests/01-ztwim/spiffe-csi-driver.yaml" "${ROOT}/rendered/spiffe-csi-driver.yaml"

echo "==> Applying operands (required order)"
oc apply -f "${ROOT}/rendered/zerotrust.yaml"
oc apply -f "${ROOT}/rendered/spire-server.yaml"
oc apply -f "${ROOT}/rendered/spire-agent.yaml"
oc apply -f "${ROOT}/rendered/spiffe-csi-driver.yaml"
oc apply -f "${ROOT}/rendered/oidc-discovery-provider.yaml"

echo "==> Waiting for SPIRE Server"
oc wait --for=jsonpath='{.status.readyReplicas}'=1 \
  statefulset/spire-server -n "${ZTWIM_NS}" --timeout=300s || \
  oc get statefulset,pods,pvc -n "${ZTWIM_NS}"

echo "==> Waiting for SPIRE Agent DaemonSet"
oc rollout status daemonset -l app.kubernetes.io/name=spire-agent -n "${ZTWIM_NS}" --timeout=300s

echo "==> Waiting for SPIFFE CSI Driver DaemonSet"
oc rollout status daemonset -l app.kubernetes.io/name=spiffe-csi-driver -n "${ZTWIM_NS}" --timeout=300s

echo "==> Waiting for OIDC Discovery Provider"
oc rollout status deployment -l app.kubernetes.io/name=spiffe-oidc-discovery-provider \
  -n "${ZTWIM_NS}" --timeout=300s || \
  oc get deploy,pods,route -n "${ZTWIM_NS}" | grep -i oidc || true

echo "==> Waiting for managed OIDC Route"
# Prefer ManagedRouteReady when present; fall back to route existence (operator version variance)
if ! oc wait --for=jsonpath='{.status.conditions[?(@.type=="ManagedRouteReady")].status}'=True \
  SpireOIDCDiscoveryProvider/cluster --timeout=180s 2>/dev/null; then
  oc get route -n "${ZTWIM_NS}" | grep -i oidc || true
fi

echo "==> Verifying OIDC discovery endpoint: ${JWT_ISSUER}"
for i in $(seq 1 36); do
  if curl -skf "${JWT_ISSUER}/.well-known/openid-configuration" >/tmp/ztwim-oidc.json 2>/dev/null; then
    echo "OIDC discovery OK:"
    jq '{issuer, jwks_uri}' /tmp/ztwim-oidc.json
    break
  fi
  if [[ "${i}" -eq 36 ]]; then
    echo "WARNING: OIDC discovery not reachable yet at ${JWT_ISSUER}" >&2
    echo "Check: oc get route -n ${ZTWIM_NS}" >&2
    oc get route -n "${ZTWIM_NS}" || true
  fi
  sleep 5
done

oc get ZeroTrustWorkloadIdentityManager,SpireServer,SpireAgent,SpiffeCSIDriver,SpireOIDCDiscoveryProvider cluster -o wide 2>/dev/null || true
echo "ZTWIM operands deployed."
