#!/usr/bin/env bash
# Prepare the OpenShift Web Terminal environment for this demo.
# Safe to re-run. Assumes you extracted the guide under $HOME/ztwim-vault-demo
# (or are already in the repo root).
set -euo pipefail

# Resolve repo root: prefer cwd if it looks like the guide, else $HOME/ztwim-vault-demo
if [[ -f ./scripts/00-env.sh ]]; then
  ROOT="$(pwd)"
elif [[ -f "${HOME}/ztwim-vault-demo/scripts/00-env.sh" ]]; then
  ROOT="${HOME}/ztwim-vault-demo"
  cd "${ROOT}"
else
  GUIDE_NS="${GUIDE_NS:-ztwim-vault-demo-guide}"
  CM_NAME="${CM_NAME:-ztwim-vault-demo-bundle}"
  echo "==> Guide not found locally; extracting ConfigMap ${GUIDE_NS}/${CM_NAME}"
  mkdir -p /tmp/ztwim-bundle "${HOME}/ztwim-vault-demo"
  oc extract "configmap/${CM_NAME}" -n "${GUIDE_NS}" --to=/tmp/ztwim-bundle --confirm
  tar -xzf /tmp/ztwim-bundle/ztwim-vault-demo.tar.gz -C "${HOME}/ztwim-vault-demo"
  ROOT="${HOME}/ztwim-vault-demo"
  cd "${ROOT}"
fi

echo "==> Guide root: ${ROOT}"

echo "==> Checking CLI tools (Web Terminal image includes oc/helm/jq)"
missing=0
for bin in oc helm jq curl tar; do
  if ! command -v "${bin}" >/dev/null 2>&1; then
    echo "  MISSING: ${bin}"
    missing=1
  else
    echo "  ok: ${bin} ($(command -v "${bin}"))"
  fi
done
if [[ "${missing}" -ne 0 ]]; then
  echo "ERROR: required tools missing from this terminal image" >&2
  exit 1
fi

if ! command -v envsubst >/dev/null 2>&1; then
  echo "  note: envsubst not found — deploy scripts will use sed fallback"
fi

# Extend idle timeout for customer demos (default is often ~15m)
if command -v wtoctl >/dev/null 2>&1; then
  echo "==> Extending Web Terminal timeout to 4h (demo-friendly)"
  wtoctl set timeout 4h 2>/dev/null || wtoctl set timeout 240m 2>/dev/null || \
    echo "  (could not set timeout — continue; re-open terminal if it idles out)"
else
  echo "==> wtoctl not available; if the terminal times out, reopen from the console icon"
fi

chmod +x "${ROOT}/scripts/"*.sh 2>/dev/null || true

# shellcheck disable=SC1091
source "${ROOT}/scripts/00-env.sh"

cat <<EOF

========================================
 Web Terminal ready for ZTWIM + Vault
========================================
Run the demo (cluster-admin required):

  cd ${ROOT}
  bash scripts/01-install-operator.sh
  bash scripts/02-deploy-ztwim.sh
  bash scripts/03-install-vault.sh
  export VAULT_ADDR="http://\$(oc get route vault -n vault -o jsonpath='{.spec.host}')"
  export ROOT_TOKEN="\$(jq -r .root_token vault-keys.json)"
  bash scripts/04-configure-vault-jwt.sh
  bash scripts/05-deploy-demo.sh
  bash scripts/06-verify.sh

Cleanup when finished:

  bash scripts/99-cleanup.sh
  # full wipe including operators:
  REMOVE_OPERATOR=true REMOVE_WEB_TERMINAL=true bash scripts/99-cleanup.sh

EOF
