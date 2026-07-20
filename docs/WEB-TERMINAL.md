# Demo from the OpenShift Web Terminal

Use the console’s embedded terminal so customers never leave the browser.

## 1. Install the Web Terminal Operator

From a machine with `oc` (or an existing terminal):

```bash
bash scripts/00-install-web-terminal.sh
```

Or apply:

```bash
oc apply -f manifests/00-web-terminal/subscription.yaml
```

Wait until CSVs for `web-terminal` (and usually `devworkspace-operator`) show **Succeeded** in `openshift-operators`.

## 2. Open the terminal in the console

1. Log into the OpenShift web console as `cluster-admin` (or a user that can install operators / manage the demo namespaces).
2. Click the **command-line terminal** icon in the masthead.
3. Start the terminal (project can be `default` or any project you can use).

You are already logged in as that user. Default tooling includes `oc`, `helm`, `jq`, `kubectl`.

## 3. Sync this guide into the cluster (once per version)

The Web Terminal cannot see your laptop disk. Push the guide into a ConfigMap:

```bash
# on your laptop (repo root)
bash scripts/sync-guide-to-cluster.sh
```

## 4. Bootstrap inside the Web Terminal

Paste into the Web Terminal:

```bash
wtoctl set timeout 4h   # optional; keeps demos from idling out (~15m default)

oc extract configmap/ztwim-vault-demo-bundle -n ztwim-vault-demo-guide --to=/tmp --confirm
mkdir -p $HOME/ztwim-vault-demo
tar -xzf /tmp/ztwim-vault-demo.tar.gz -C $HOME/ztwim-vault-demo
cd $HOME/ztwim-vault-demo
bash scripts/bootstrap-web-terminal.sh
```

## 5. Run the demo (same scripts)

```bash
cd $HOME/ztwim-vault-demo
bash scripts/01-install-operator.sh
bash scripts/02-deploy-ztwim.sh
bash scripts/03-install-vault.sh
export VAULT_ADDR="http://$(oc get route vault -n vault -o jsonpath='{.spec.host}')"
export ROOT_TOKEN="$(jq -r .root_token vault-keys.json)"
bash scripts/04-configure-vault-jwt.sh
bash scripts/05-deploy-demo.sh
bash scripts/06-verify.sh
```

## 6. Cleanup

Still in the Web Terminal (or from your laptop with the repo):

```bash
cd $HOME/ztwim-vault-demo   # or your laptop checkout
bash scripts/99-cleanup.sh
```

Full wipe (demo + Vault + ZTWIM operands + ZTWIM Operator + Web Terminal subscription + guide bundle):

```bash
REMOVE_OPERATOR=true \
REMOVE_WEB_TERMINAL=true \
REMOVE_GUIDE_BUNDLE=true \
  bash scripts/99-cleanup.sh
```

| Variable | Default | Effect |
|---|---|---|
| `REMOVE_DEMO` | `true` | Demo namespace + ClusterSPIFFEID |
| `REMOVE_VAULT` | `true` | Vault Helm release + namespace |
| `REMOVE_ZTWIM` | `true` | ZTWIM CRs + SPIRE PVCs |
| `REMOVE_OPERATOR` | `false` | ZTWIM OLM install |
| `REMOVE_WEB_TERMINAL` | `false` | Web Terminal subscription |
| `REMOVE_GUIDE_BUNDLE` | `false` | `ztwim-vault-demo-guide` namespace |

## Tips

- Re-run `sync-guide-to-cluster.sh` after you change manifests/scripts, then re-extract in the Web Terminal.
- If `envsubst` is missing, deploy scripts automatically fall back to `sed`.
- Vault keys are written to `vault-keys.json` in the guide directory inside the terminal — treat as sensitive; cleanup deletes the local copy when `REMOVE_VAULT=true`.
- **Login:** opening the Web Terminal from the console already authenticates you as that console user — you do not run `oc login` again unless the session expired.
- Do not paste cluster tokens, kubeadmin passwords, or `vault-keys.json` into chat, slides, or git.
