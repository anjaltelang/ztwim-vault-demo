apiVersion: operator.openshift.io/v1alpha1
kind: SpireServer
metadata:
  name: cluster
  labels:
    app.kubernetes.io/part-of: ztwim-vault-demo
spec:
  logLevel: info
  logFormat: text
  # Must match SpireOIDCDiscoveryProvider.spec.jwtIssuer
  jwtIssuer: "https://oidc-discovery.${TRUST_DOMAIN}"
  caValidity: 24h
  defaultX509Validity: 1h
  defaultJWTValidity: 5m
  jwtKeyType: rsa-2048
  caSubject:
    country: US
    organization: ZTWIM Vault Demo
    commonName: SPIRE Server CA
  persistence:
    size: 5Gi
    accessMode: ReadWriteOnce
    storageClass: "${STORAGE_CLASS}"
  datastore:
    databaseType: sqlite3
    connectionString: /run/spire/data/datastore.sqlite3
    tlsSecretName: ""
    maxOpenConns: 100
    maxIdleConns: 10
    connMaxLifetime: 0
    disableMigration: "false"
