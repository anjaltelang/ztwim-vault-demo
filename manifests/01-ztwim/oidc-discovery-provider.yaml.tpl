apiVersion: operator.openshift.io/v1alpha1
kind: SpireOIDCDiscoveryProvider
metadata:
  name: cluster
  labels:
    app.kubernetes.io/part-of: ztwim-vault-demo
spec:
  logLevel: info
  logFormat: text
  csiDriverName: csi.spiffe.io
  # Must match SpireServer.spec.jwtIssuer
  jwtIssuer: "https://oidc-discovery.${TRUST_DOMAIN}"
  replicaCount: 1
  # Operator creates Route oidc-discovery.<apps-domain>
  managedRoute: "true"
  # Omit externalSecretRef unless providing a custom TLS secret for the managed route
