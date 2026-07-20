# Customer demo script (10–15 minutes)

**Preferred:** run from the OpenShift **Web Terminal** so the customer stays in the console ([docs/WEB-TERMINAL.md](docs/WEB-TERMINAL.md)).

Pre-stage through Step 5 (`bash scripts/05-deploy-demo.sh`) so Helper has already written `/svids/jwt_vault.token`.

## Setup before the customer joins

```bash
# Laptop once:
bash scripts/00-install-web-terminal.sh
bash scripts/sync-guide-to-cluster.sh

# Web Terminal:
wtoctl set timeout 4h
# extract guide (see docs/WEB-TERMINAL.md), then:
source scripts/00-env.sh   # bash: source … / or run scripts with bash
export VAULT_ADDR="http://$(oc get route vault -n vault -o jsonpath='{.spec.host}')"
oc get pods -n zero-trust-workload-identity-manager
oc get pods -n vault
oc get pods -n ztwim-vault-demo
curl -sk "https://oidc-discovery.${TRUST_DOMAIN}/.well-known/openid-configuration" | jq .issuer
```

## Narrative

1. **Problem (1 min)** — Apps need Vault secrets without long-lived tokens in Kubernetes Secrets.

2. **Platform identity (2 min)** — ZTWIM SPIRE agent + OIDC discovery (issuance on the cluster, OIDC as the wire format Vault already understands):

   ```bash
   oc get ds spire-agent,spire-spiffe-csi-driver -n zero-trust-workload-identity-manager
   curl -sk "https://oidc-discovery.${TRUST_DOMAIN}/.well-known/openid-configuration" | jq '{issuer, jwks_uri}'
   ```

3. **CSI + SPIFFE Helper (2 min)** — Show the pod has no Vault credentials; Helper writes identity files (no app SDK):

   ```bash
   POD=$(oc get pod -n ztwim-vault-demo -l app=vault-client -o jsonpath='{.items[0].metadata.name}')
   oc get pod "$POD" -n ztwim-vault-demo -o jsonpath='{range .spec.containers[*]}{.name}{" -> "}{.image}{"\n"}{end}'
   oc exec -n ztwim-vault-demo "$POD" -c spiffe-helper -- ls -la /spiffe-workload-api /svids
   ```

4. **Live proof (5 min)**

   ```bash
   ./scripts/06-verify.sh
   ```

   Walk JWT claims (`sub` = SPIFFE ID) → Vault login → `hello-from-vault`.

5. **Close (1 min)** — “OIDC is how Vault verified the JWT; ZTWIM is why that JWT existed and was scoped to this workload.”
