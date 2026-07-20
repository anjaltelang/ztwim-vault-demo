# OpenShift ZTWIM + HashiCorp Vault

This guide walks you through using **Red Hat Zero Trust Workload Identity Manager (ZTWIM)** so a workload can read secrets from **HashiCorp Vault** without long-lived Vault credentials in the pod.

You install the ZTWIM Operator, deploy SPIRE and OIDC discovery on OpenShift, stand up a lab Vault, bind Vault JWT auth to a SPIFFE workload identity, then run a sample app that receives a short-lived JWT via the SPIFFE CSI driver and SPIFFE Helper.

**Target:** OpenShift 4.20+ (validated with ZTWIM **1.1** and SPIFFE Helper).  
**Product docs:** [Zero Trust Workload Identity Manager](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager) · [Product overview](https://www.redhat.com/en/technologies/cloud-computing/openshift/zero-trust-workload-identity-manager)

---

## What you will build

| Step | What you do | Why it matters |
|---|---|---|
| **Login** | Authenticate to the cluster | You need rights to install operators and cluster-scoped CRs |
| **1 – Operator** | Install ZTWIM with OLM | Supported SPIFFE/SPIRE lifecycle on OpenShift |
| **2 – Operands** | Deploy SPIRE server, agent, CSI, OIDC discovery | The platform can issue and publish verifiable workload identities |
| **3 – Vault** | Install a lab Vault | A secret store that will trust SPIFFE JWTs |
| **4 – JWT auth** | Point Vault at ZTWIM OIDC; bind a SPIFFE ID | Authorize by workload identity instead of shared passwords |
| **5 – Workload** | Deploy CSI + SPIFFE Helper + app | The app gets a JWT **file** without speaking the Workload API |
| **6 – Verify** | JWT → Vault login → read secret | Confirm the full path works end to end |
| **7 – Cleanup** | Tear down the lab (and optional operators) | Leave the cluster as you found it |

```text
┌──────────────────────┐  read JWT file   ┌─────────────────────┐
│  client (UBI app)    │ ◄─────────────── │  spiffe-helper      │
│  no Workload API SDK │   /svids/*.token │  (ZTWIM 1.1 image)  │
└──────────┬───────────┘                  └──────────┬──────────┘
           │ Vault JWT login                         │ Workload API
           ▼                                         ▼
┌──────────────────────┐                  ┌─────────────────────┐
│  HashiCorp Vault     │                  │ CSI csi.spiffe.io   │
│  auth/jwt + KV       │                  │ → node SPIRE agent  │
└──────────────────────┘                  └──────────┬──────────┘
                                                     ▼
                                          ┌─────────────────────┐
                                          │ ZTWIM SPIRE server  │
                                          │ + OIDC discovery    │
                                          └─────────────────────┘
```

**In short:** ZTWIM issues identity → SPIFFE Helper exposes it as a file → Vault authorizes by the SPIFFE `sub` claim. No static Vault token lives in the pod.

---

## Access and login (do this first)

You need a user that can install operators and create cluster-scoped CRs (typically **`cluster-admin`** / `kube:admin`).

### Option A — OpenShift Web Terminal

Useful if you prefer to run everything from the console without installing tools on your laptop.

1. Install Web Terminal once: `bash scripts/00-install-web-terminal.sh`
2. Sync this guide into the cluster: `bash scripts/sync-guide-to-cluster.sh`
3. Open the **OpenShift web console** and log in (SSO, kubeadmin, or your IdP).
4. Click the **command-line terminal** icon in the masthead.
5. Extract and bootstrap (you are already logged in as the console user):

```bash
wtoctl set timeout 4h
oc extract configmap/ztwim-vault-demo-bundle -n ztwim-vault-demo-guide --to=/tmp --confirm
mkdir -p $HOME/ztwim-vault-demo
tar -xzf /tmp/ztwim-vault-demo.tar.gz -C $HOME/ztwim-vault-demo
cd $HOME/ztwim-vault-demo
bash scripts/bootstrap-web-terminal.sh
oc whoami
```

Details: [docs/WEB-TERMINAL.md](docs/WEB-TERMINAL.md)

### Option B — Laptop `oc` login

**Token login** (preferred; console → user menu → *Copy login command*):

```bash
oc login --token=<paste-token-here> --server=https://api.<cluster>:6443
oc login --token=<paste-token-here> --server=https://api.<cluster>:6443 --insecure-skip-tls-verify=true
```

**Password login:**

```bash
oc login https://api.<cluster>:6443 -u <username>
# prompted for password — do not paste passwords into scripts or git
```

```bash
oc whoami
oc get clusterversion
```

> **Never** commit tokens, kubeconfigs, or `vault-keys.json`.

### Option C — Existing kubeconfig

```bash
export KUBECONFIG=/path/to/kubeconfig
oc whoami
```

---

## Secrets and sensitive data

| Item | In git? | Notes |
|---|---|---|
| Cluster passwords / API tokens / kubeconfigs | **No** | Supply at login only |
| Vault root token / unseal key | **No** | Runtime `vault-keys.json` (**gitignored**) |
| Demo KV value `hello-from-vault` | Yes | Intentional non-sensitive placeholder |
| SPIFFE Helper image digest | Yes | Public image ref, not a credential |
| Ingress CA / rendered PEMs | **No** | Under `rendered/` (**gitignored**) |

---

## Prerequisites

| Requirement | Notes |
|---|---|
| OpenShift 4.20+ | `cluster-admin` |
| CLI | `oc`, `helm`, `jq`, `curl` — or Web Terminal |
| Storage | Default `StorageClass` (or `STORAGE_CLASS`) |
| Network | Pull Vault + `registry.redhat.io/.../spiffe-helper-rhel9` |

```bash
export TRUST_DOMAIN=apps.mycluster.example.com   # default: cluster apps domain
export STORAGE_CLASS=ssd-csi
export CLUSTER_NAME=demo-cluster
```

---

## Quick start (scripted)

After [login](#access-and-login-do-this-first):

```bash
chmod +x scripts/*.sh
bash scripts/00-env.sh

bash scripts/01-install-operator.sh
bash scripts/02-deploy-ztwim.sh
bash scripts/03-install-vault.sh
export VAULT_ADDR="http://$(oc get route vault -n vault -o jsonpath='{.spec.host}')"
export ROOT_TOKEN="$(jq -r .root_token vault-keys.json)"
bash scripts/04-configure-vault-jwt.sh
bash scripts/05-deploy-demo.sh
bash scripts/06-verify.sh
```

**Success:** `message: hello-from-vault` and a SUCCESS banner.

Then tear down with [Step 7 — Cleanup](#step-7--cleanup).

If you are presenting this live, see [DEMO-SCRIPT.md](DEMO-SCRIPT.md) for a shorter talk track.

---

## Step-by-step walkthrough

Follow the steps in order. Each one explains what you are installing, why Red Hat’s Zero Trust Workload Identity Manager helps here, what you should see, and where to read more in the [product documentation](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager).

### Step 0 — Confirm access and environment

**What**  
Verify `oc` (or Web Terminal) access. `scripts/00-env.sh` detects the cluster apps domain, default StorageClass, and the OIDC issuer hostname ZTWIM will use (`oidc-discovery.<apps-domain>`).

**Why**  
ZTWIM treats the **trust domain** as a first-class, mostly immutable setting. Red Hat recommends aligning it with the cluster apps domain so automatically created Routes and federation endpoints get the right hostnames. A mismatched trust domain often breaks discovery later (Vault cannot reach the issuer URL, or the issuer claim does not match the Route). Setting this correctly up front avoids that class of OIDC misconfiguration.

**Docs:** [About Zero Trust Workload Identity Manager](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager)

```bash
oc whoami
oc version
source scripts/00-env.sh    # use bash; prints TRUST_DOMAIN, JWT_ISSUER, …
```

**Expect:** `TRUST_DOMAIN` equals your apps domain (for example `apps.mycluster.example.com`), and `JWT_ISSUER` is `https://oidc-discovery.<TRUST_DOMAIN>`.

---

### Step 1 — Install the ZTWIM Operator

**What**  
OLM installs the Zero Trust Workload Identity Manager Operator into the `zero-trust-workload-identity-manager` namespace (`stable-v1` channel from `redhat-operators`). The Operator does not issue identities by itself yet — it watches CRs and reconciles SPIRE components in later steps.

**Why**  
You can run SPIRE from a Helm chart or stand up a generic OIDC issuer in front of Vault, but then you own upgrades, OpenShift integration (Routes, permissions, operand health), and support. ZTWIM is Red Hat’s **supported Day-2 Operator** for SPIFFE/SPIRE on OpenShift: CRDs, lifecycle, and documented federation paths (including Vault). Installing it makes workload identity a **platform capability**, not a one-off chart next to your app.

Vault will still use OIDC/JWKS later; ZTWIM is what **produces** those identities under OpenShift policy.

**Docs:** [Installing Zero Trust Workload Identity Manager](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#installing-zero-trust-workload-identity-manager) (console or CLI)

```bash
bash scripts/01-install-operator.sh
# or: oc apply -f manifests/00-operator/
```

**Expect:** CSV `PHASE=Succeeded`; `zero-trust-workload-identity-manager-controller-manager` Deployment Available.

**Next:** turn on the SPIRE control plane with the operand CRs.

---

### Step 2 — Deploy ZTWIM operands (SPIRE + CSI + OIDC discovery)

**What**  
Create the operand custom resources **in the order required by the product**:

1. **`ZeroTrustWorkloadIdentityManager`** — trust domain and cluster name for this SPIRE deployment  
2. **`SpireServer`** — central authority that issues SVIDs (X.509 and JWT)  
3. **`SpireAgent`** — DaemonSet on nodes; performs node and workload attestation  
4. **`SpiffeCSIDriver`** — mounts the SPIFFE Workload API socket into pods via CSI (`csi.spiffe.io`)  
5. **`SpireOIDCDiscoveryProvider`** — exposes OIDC discovery and JWKS (typically via a managed OpenShift Route at `oidc-discovery.<apps-domain>`)

After this step, each node has a SPIRE agent that can attest workloads, pods can reach that agent through CSI, and Vault can discover how to validate SPIRE-issued JWTs through the OIDC discovery endpoint.

**Why**  
These operands are the control plane that makes workload identity concrete on the cluster:

- **Node and workload attestation** — The SPIRE agent runs as a DaemonSet and attests each Kubernetes **node**, then attests each **workload** (pod) that asks for an identity. Only after that attestation succeeds does the SPIRE **server** issue a short-lived SPIFFE SVID (X.509 or JWT) for that specific workload. That is different from copying a long-lived Vault AppRole or token into a Kubernetes Secret.
- **SPIFFE CSI driver** — Pods do not get identity by mounting a hostPath to the agent socket. The CSI driver (`csi.spiffe.io`) mounts the Workload API socket into the pod so the workload (or SPIFFE Helper) can request an SVID from the agent on its node.
- **OIDC discovery** — SPIRE’s OIDC discovery provider publishes `/.well-known/openid-configuration` and JWKS for the JWT-SVIDs SPIRE issues. That is how you **connect Vault to SPIRE**: configure Vault’s JWT/OIDC auth with this discovery URL so Vault can fetch SPIRE’s public keys and validate workload JWTs. It is federation to a secret store, not a human login IdP.

Product docs list Vault (and Entra ID) among verified OIDC federation targets for this pattern.

**Docs:**

- [Deploying ZTWIM operands](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#deploying-zero-trust-workload-identity-manager-operands) (required sequence)  
- [Deploying the SPIRE Server](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#deploying-the-spire-server_zero-trust-workload-identity-manager)  
- [Deploying the SPIRE Agent](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#deploying-the-spire-agent_zero-trust-workload-identity-manager)  
- [Deploying the SPIFFE CSI driver](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#deploying-the-spiffe-csi-driver_zero-trust-workload-identity-manager)  
- [Deploying the OIDC discovery provider](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#deploying-the-spire-oidc-discovery-provider_zero-trust-workload-identity-manager)  
- [OIDC federation overview](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#zero-trust-workload-identity-manager-oidc-federation)

```bash
bash scripts/02-deploy-ztwim.sh
```

**Expect:**

```bash
oc get pods -n zero-trust-workload-identity-manager
# server, agent DaemonSet, CSI DaemonSet, oidc-discovery-provider Running

curl -sk "https://oidc-discovery.${TRUST_DOMAIN}/.well-known/openid-configuration" | jq '{issuer, jwks_uri}'
```

That discovery document (and its JWKS) is what Vault will use in Step 4 to validate JWT-SVIDs. The JWTs themselves are issued only after node and workload attestation succeed.

---

### Step 3 — Install Vault (lab secret store)

**What**  
Install a **lab-only** standalone HashiCorp Vault via Helm, expose it with an OpenShift Route, initialize and unseal it (single share for simplicity), and save the root token / unseal key to `vault-keys.json` (gitignored). For production, point at your real Vault; this cluster-local Vault exists so federation is self-contained.

**Why**  
Vault is the **consumer** of identity. ZTWIM does not replace your secret manager — it gives Vault a stronger answer to “who is this workload?” The product documentation walks Vault OIDC because Vault is a common enterprise secret store and a **verified** ZTWIM OIDC federation target.

TLS is disabled on the Vault listener here for lab simplicity; that is **not** a production recommendation.

**Docs:** [About Vault OpenID Connect](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#ztwim-about-vault-oidc_zero-trust-workload-identity-manager) (includes install / init flow in the product guide)

```bash
bash scripts/03-install-vault.sh
export VAULT_ADDR="http://$(oc get route vault -n vault -o jsonpath='{.spec.host}')"
export ROOT_TOKEN="$(jq -r .root_token vault-keys.json)"
curl -s "$VAULT_ADDR/v1/sys/health" | jq
```

**Expect:** Vault initialized and unsealed; pod Ready; `vault-keys.json` present locally (sensitive).

**Next:** configure this Vault to trust ZTWIM’s OIDC issuer — the same pattern you would use with an existing Vault.

---

### Step 4 — Configure Vault JWT auth against ZTWIM

**What**  
Inside Vault you:

1. Enable the KV engine and write a demo secret (`secret/ztwim`).  
2. Enable the **JWT** auth method.  
3. Configure it with ZTWIM’s `oidc_discovery_url` and the OpenShift **ingress CA** (so Vault can fetch discovery/JWKS over the HTTPS Route).  
4. Create a policy that can read the demo secret.  
5. Create a JWT **role** that accepts a login only when the JWT’s claims match both:
   - **`bound_claims.sub`** — the workload’s SPIFFE ID (who the token is for)  
   - **`bound_audiences`** — includes `vault` (what the token is intended for)

SPIRE issues the JWT-SVID with `sub` set to that SPIFFE ID and `aud` including `vault`. Vault’s role requires **both** claims: the right workload identity **and** the right audience. A valid JWT for a different SPIFFE ID, or the same SPIFFE ID with a different audience, is rejected.

**Why**  
Compare with approaches you may already use:

- **AppRole / token in a Secret** — shared secret, rotation pain, wide blast radius if leaked.  
- **Vault Kubernetes auth** — proves a ServiceAccount to the Kubernetes API; useful, but tied to that cluster’s SA model, not a portable SPIFFE identity.

With ZTWIM, Vault still uses its standard JWT/OIDC auth method, but authorization is claim-based on the SPIFFE identity SPIRE minted after attestation. Binding **`sub` to `aud`** on the role is what scopes access: this workload may use this token only for Vault (not for some other audience), and only this SPIFFE ID may log in to this role. The product guide’s Vault JWT configuration section is the supported reference for this wiring.

**Docs:**

- [About Vault OpenID Connect](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#ztwim-about-vault-oidc_zero-trust-workload-identity-manager)  
- [Configuring JSON Web Token authentication with SPIRE](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#ztwim-configuring-json-web-token-authentication-with-spire_zero-trust-workload-identity-manager)  
- [OIDC federation](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#zero-trust-workload-identity-manager-oidc-federation) (Vault listed among verified providers)

```bash
bash scripts/04-configure-vault-jwt.sh
```

| Vault object | Purpose |
|---|---|
| `secret/ztwim` | Demo payload (`hello-from-vault`) |
| `auth/jwt` | OIDC discovery → ZTWIM issuer + JWKS (how Vault validates SPIRE JWTs) |
| `ztwim-policy` | Grants read on `secret/ztwim` after a successful JWT login |
| `ztwim-role` | Login allowed only when JWT `sub` is `spiffe://…/ns/ztwim-vault-demo/sa/vault-client` **and** JWT `aud` includes `vault` — the SPIFFE identity is bound to the Vault audience |

Vault does not accept “any JWT from the cluster.” The role requires a matching **`sub` (SPIFFE ID) and `aud` (vault)** together.

---

### Step 5 — Deploy the sample workload (CSI + SPIFFE Helper)

**What**  
You deploy:

- A **`ClusterSPIFFEID`** that selects the demo namespace/pods and templates the SPIFFE ID (`spiffe://{{ trust }}/ns/…/sa/…`). On ZTWIM, `spec.className` must be `zero-trust-workload-identity-manager-spire` or the controller ignores the CR.  
- A Deployment with three parts:
  - **CSI volume** `csi.spiffe.io` mounted at `/spiffe-workload-api` — the node SPIRE agent’s Workload API socket  
  - **SPIFFE Helper** sidecar (supported ZTWIM 1.1 image) — talks to that socket, writes JWT/X.509 under `/svids` (including `jwt_vault.token` for audience `vault`)  
  - **App container** (UBI minimal) — only waits for / reads the JWT **file**; no SPIRE SDK

**Why**  
This is where ZTWIM’s value shows up for application teams:

- Without CSI + Helper, using SPIFFE often means rewriting apps or shipping a custom image that runs `spire-agent api fetch`.  
- With **CSI**, pods get the Workload API the OpenShift-supported way.  
- With **SPIFFE Helper** (supported in ZTWIM 1.1), existing apps consume identity as files on a shared volume — renew and rotate without app rewrites.

OIDC alone does not deliver credentials into the pod. ZTWIM does: register (`ClusterSPIFFEID`) → attest/issue (agent/server) → deliver (CSI) → adapt for real apps (Helper) → present OIDC-compatible JWTs to Vault.

**Docs:**

- [SPIFFE CSI driver](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#deploying-the-spiffe-csi-driver_zero-trust-workload-identity-manager)  
- [Deploying a demonstration application (related workload patterns)](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#ztwim-deploying-a-demonstration-application_zero-trust-workload-identity-manager)  
- [ZTWIM 1.1 GA — SPIFFE Helper](https://www.redhat.com/en/blog/zero-trust-workload-identity-manager-11-generally-available-red-hat-openshift)  
- [ClusterSPIFFEID](https://github.com/spiffe/spire-controller-manager/blob/main/docs/clusterspiffeid-crd.md)

```bash
bash scripts/05-deploy-demo.sh
```

**Expect:** Pod `2/2` Ready; Helper logs a SPIFFE ID; `/svids` lists `jwt_vault.token` (and X.509 material).

```bash
POD=$(oc get pod -n ztwim-vault-demo -l app=vault-client -o jsonpath='{.items[0].metadata.name}')
oc logs -n ztwim-vault-demo "$POD" -c spiffe-helper --tail=20
oc exec -n ztwim-vault-demo "$POD" -c spiffe-helper -- ls -la /spiffe-workload-api /svids
```

```text
spiffe://<TRUST_DOMAIN>/ns/ztwim-vault-demo/sa/vault-client
```

The app container never called SPIRE or Vault’s OIDC APIs to mint identity — Helper fetched an attested JWT into a file.

---

### Step 6 — Verify end to end

**What**  
`scripts/06-verify.sh` proves the full chain from the pod’s identity file to a Vault secret. It does the following:

1. **Locate the sample pod** — Finds the `vault-client` pod in `ztwim-vault-demo` and waits until it is Ready (so SPIFFE Helper has had time to write the JWT).
2. **Inspect delivery** — Lists the containers and shows `/spiffe-workload-api` (CSI-mounted Workload API socket) and `/svids` (files written by Helper, including `jwt_vault.token`).
3. **Read the JWT from the app container** — Cats `/svids/jwt_vault.token` from the `client` container. Helper may store the token base64-encoded; the script decodes it to a raw JWT (`eyJ…`).
4. **Decode and display claims** — Prints the JWT payload (without verifying the signature locally) so you can inspect:
   - **`iss`** — ZTWIM OIDC issuer (`https://oidc-discovery.<TRUST_DOMAIN>`)
   - **`sub`** — SPIFFE ID (`spiffe://<TRUST_DOMAIN>/ns/ztwim-vault-demo/sa/vault-client`)
   - **`aud`** — includes `vault` (the audience Helper requested and Vault’s role requires)
5. **Log in to Vault with the JWT** — `POST` to Vault `auth/jwt/login` with that JWT and the `ztwim-role`. Vault validates the signature via OIDC discovery/JWKS, then checks that `sub` and `aud` match the role bindings from Step 4. On success you get a short-lived Vault **client token** (not a root token).
6. **Read the secret** — Uses that client token to `GET secret/ztwim` and expects `message: hello-from-vault`.

Nothing in this path uses a static Vault credential from the pod. The only long-lived secret material on disk for the demo is `vault-keys.json` on your workstation (for lab admin); the workload never sees it.

**Why**  
This confirms the full path:

1. **Issuance** — ZTWIM/SPIRE attested the node and workload and minted a short-lived JWT-SVID.  
2. **Delivery** — CSI + Helper put that credential where the app can use it as a file.  
3. **Verification** — Vault fetched JWKS from ZTWIM’s OIDC discovery endpoint and validated the JWT.  
4. **Authorization** — Vault’s role accepted the login only because JWT `sub` (SPIFFE ID) and `aud` (`vault`) both matched.

Putting a Vault token into a pod only proves secret retrieval. Decoding the JWT claims and watching Vault accept them shows why ZTWIM matters: the token exists because the platform attested this workload, and Vault only accepts that scoped identity for this audience.

**Docs:** [Authenticating and retrieving the secret](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#ztwim-authenticating-and-retrieving-the-secret_zero-trust-workload-identity-manager)

```bash
bash scripts/06-verify.sh
```

**Expect:** Decoded JWT claims matching the SPIFFE ID and `aud=vault`, a Vault client token from JWT login, SUCCESS banner, and `message: hello-from-vault`.

**Note:** The demo `ClusterSPIFFEID` sets `jwtTtl: 10m`, so JWT-SVIDs stay short-lived while giving enough time for setup between deploy and verify. SPIFFE Helper renews `/svids/jwt_vault.token` in the background. If you pause longer than that, or Helper renewal lags, Vault may reject the login with `token is expired`. `06-verify.sh` waits briefly for a renewed file; if it is still stale, restart the demo pod and re-run verify (see [Troubleshooting](#troubleshooting)).

No Vault credential was baked into the pod. OIDC discovery/JWKS is how Vault verified the token; ZTWIM attestation and issuance are why that token existed and why it was scoped to this workload and audience.

---

### Step 7 — Cleanup

**What**  
When you are done, tear down the lab so you do not leave demo Vault, demo workloads, or SPIRE operands behind. `scripts/99-cleanup.sh` removes resources in a safe order. By default it deletes:

| Removed by default | What goes away |
|---|---|
| Demo workload | `ztwim-vault-demo` namespace, Deployment, `ClusterSPIFFEID` |
| Lab Vault | Helm release, `vault` namespace, local `vault-keys.json` |
| ZTWIM operands | OIDC discovery, CSI, agents, server, and related PVCs (reverse of install order) |

Operators stay installed unless you opt in — useful if you will re-run the lab on the same cluster:

| Optional flag | Effect |
|---|---|
| `REMOVE_OPERATOR=true` | ZTWIM OLM Subscription / CSV / namespace |
| `REMOVE_WEB_TERMINAL=true` | Web Terminal Operator Subscription |
| `REMOVE_GUIDE_BUNDLE=true` | Guide ConfigMap namespace (`ztwim-vault-demo-guide`) |

**Why**  
The lab Vault holds a root token on disk, and the ZTWIM operands consume node resources (agent DaemonSet, CSI, PVCs). Cleaning up avoids leftover secrets, Routes, and storage after you finish verifying the flow. Keeping the Operator installed (default) is fine if you plan another run; remove it when you want the cluster fully restored.

```bash
# Default: remove demo + Vault + ZTWIM operands; keep Operators
bash scripts/99-cleanup.sh

# Full tear-down including Operators and the synced guide bundle
REMOVE_OPERATOR=true REMOVE_WEB_TERMINAL=true REMOVE_GUIDE_BUNDLE=true \
  bash scripts/99-cleanup.sh
```

**Expect:** Demo and Vault namespaces gone; ZTWIM operand pods/CRs gone (unless you set `REMOVE_ZTWIM=false`); Operators removed only if you set the optional flags.

---

## Repository layout

```text
manifests/
  00-web-terminal/  Web Terminal Operator Subscription
  00-operator/      ZTWIM OLM install
  01-ztwim/         ZTWIM CRs (templated)
  02-vault/         Vault Helm values
  03-demo/          ClusterSPIFFEID + Helper workload
scripts/            00–06 install/verify, sync/bootstrap, 99-cleanup
docs/WEB-TERMINAL.md
DEMO-SCRIPT.md
```

---

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `oc login` EOF / OAuth unreachable | Apps/OAuth not reachable from your network | Token login, kubeconfig, or Web Terminal |
| CSV stuck | Catalog / pull | `oc get events -n zero-trust-workload-identity-manager` |
| SPIRE PVC Pending | Wrong StorageClass | Delete SpireServer + PVC; set `STORAGE_CLASS` (immutable) |
| OIDC curl fails | Route not ready | Check `SpireOIDCDiscoveryProvider` / Route |
| Vault JWT config fails on discovery | Ingress CA / DNS | `default-ingress-cert`; issuer must resolve |
| No `/svids/jwt_vault.token` | Helper / registration | `oc logs -c spiffe-helper`; `ClusterSPIFFEID` `className` |
| Vault login: `token is expired` | JWT-SVID past `exp` (`jwtTtl: 10m`); Helper file not renewed yet | Wait for Helper renewal, or `oc delete pod -n ztwim-vault-demo -l app=vault-client` then re-run `06-verify.sh` |
| Vault login claim mismatch | Wrong `sub` / `aud` | Decode JWT vs role bindings |
| Vault sealed after restart | Lab Vault sealed | Unseal with `vault-keys.json` |

### Common pitfalls

1. Operand **order** matters ([docs](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#deploying-zero-trust-workload-identity-manager-operands)).  
2. `trustDomain` ≈ apps domain; Server and OIDC `jwtIssuer` must match.  
3. `ClusterSPIFFEID.spec.className: zero-trust-workload-identity-manager-spire`.  
4. Vault trusts the **ingress CA** for OIDC HTTPS (SPIRE signs JWTs; the router terminates TLS).  
5. JWT-SVIDs expire quickly (`jwtTtl: 10m`). That is expected; do not treat expiry as a Vault misconfig — refresh the token (Helper renewal or pod restart) and retry.  
6. This Vault install is **lab-only**.

---

## References

- [Zero Trust Workload Identity Manager (OCP 4.22)](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager)
- [Installing ZTWIM](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#installing-zero-trust-workload-identity-manager)
- [Deploying operands](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#deploying-zero-trust-workload-identity-manager-operands)
- [OIDC federation](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#zero-trust-workload-identity-manager-oidc-federation)
- [Vault OpenID Connect with ZTWIM](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/zero-trust-workload-identity-manager#ztwim-about-vault-oidc_zero-trust-workload-identity-manager)
- [ZTWIM 1.1 GA (SPIFFE Helper)](https://www.redhat.com/en/blog/zero-trust-workload-identity-manager-11-generally-available-red-hat-openshift)
- [Vault JWT/OIDC auth](https://developer.hashicorp.com/vault/docs/auth/jwt)
- [SPIFFE / SPIRE](https://spiffe.io/)
- [Web Terminal](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/web_console/web-terminal)
