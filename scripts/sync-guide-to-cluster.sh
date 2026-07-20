#!/usr/bin/env bash
# Pack this guide into a ConfigMap so the OpenShift Web Terminal can extract it
# without needing an external git clone.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GUIDE_NS="${GUIDE_NS:-ztwim-vault-demo-guide}"
CM_NAME="${CM_NAME:-ztwim-vault-demo-bundle}"

echo "==> Creating namespace ${GUIDE_NS}"
oc create namespace "${GUIDE_NS}" --dry-run=client -o yaml | oc apply -f -

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

echo "==> Staging guide files (excluding secrets / local state)"
mkdir -p "${TMP}/bundle"
tar -C "${ROOT}" \
  --exclude='.git' \
  --exclude='rendered' \
  --exclude='vault-keys.json' \
  --exclude='.env' \
  --exclude='.env.local' \
  --exclude='*.pem' \
  -cf - . | tar -C "${TMP}/bundle" -xf -

TAR="${TMP}/ztwim-vault-demo.tar.gz"
tar -C "${TMP}/bundle" -czf "${TAR}" .

BYTES="$(wc -c < "${TAR}" | tr -d ' ')"
echo "==> Bundle size: ${BYTES} bytes"
if [[ "${BYTES}" -gt 900000 ]]; then
  echo "WARNING: ConfigMap payload is large; consider trimming the repo before sync." >&2
fi

echo "==> Creating ConfigMap ${GUIDE_NS}/${CM_NAME}"
oc create configmap "${CM_NAME}" -n "${GUIDE_NS}" \
  --from-file="ztwim-vault-demo.tar.gz=${TAR}" \
  --dry-run=client -o yaml | oc apply -f -

oc annotate configmap "${CM_NAME}" -n "${GUIDE_NS}" \
  ztwim-vault-demo/synced-at="$(date -u +%Y-%m-%dT%H:%M:%SZ)" --overwrite >/dev/null

cat <<EOF

Synced guide → configmap/${CM_NAME} (namespace ${GUIDE_NS})

Inside the OpenShift Web Terminal:

  oc extract configmap/${CM_NAME} -n ${GUIDE_NS} --to=/tmp --confirm
  mkdir -p \$HOME/ztwim-vault-demo
  tar -xzf /tmp/ztwim-vault-demo.tar.gz -C \$HOME/ztwim-vault-demo
  cd \$HOME/ztwim-vault-demo
  bash scripts/bootstrap-web-terminal.sh

EOF
