#!/usr/bin/env bash
# Install the OpenShift Web Terminal Operator (console embedded terminal).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "==> Installing Web Terminal Operator (redhat-operators / channel fast)"
oc apply -f "${ROOT}/manifests/00-web-terminal/subscription.yaml"

echo "==> Waiting for Web Terminal CSV (up to 5 minutes)"
for i in $(seq 1 60); do
  if oc get csv -n openshift-operators -o name 2>/dev/null | grep -q 'web-terminal'; then
    PHASE="$(oc get csv -n openshift-operators -o json | \
      jq -r '.items[] | select(.metadata.name|test("web-terminal")) | .status.phase' | head -1)"
    if [[ "${PHASE}" == "Succeeded" ]]; then
      echo "Web Terminal CSV: Succeeded"
      oc get csv -n openshift-operators | grep -iE 'NAME|web-terminal|devworkspace' || true
      break
    fi
  fi
  if [[ "${i}" -eq 60 ]]; then
    echo "ERROR: Web Terminal CSV not Succeeded yet:" >&2
    oc get csv -n openshift-operators | grep -iE 'web-terminal|devworkspace|NAME' || oc get csv -n openshift-operators
    exit 1
  fi
  sleep 5
done

cat <<'EOF'

Web Terminal Operator installed.

Next:
  1. Open the OpenShift console → masthead → command-line terminal icon
  2. On your laptop:  bash scripts/sync-guide-to-cluster.sh
  3. In the Web Terminal: follow docs/WEB-TERMINAL.md (extract + bootstrap)
  4. Optional: wtoctl set timeout 4h

EOF
