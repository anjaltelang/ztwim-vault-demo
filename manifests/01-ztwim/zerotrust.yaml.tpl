apiVersion: operator.openshift.io/v1alpha1
kind: ZeroTrustWorkloadIdentityManager
metadata:
  name: cluster
  labels:
    app.kubernetes.io/name: zero-trust-workload-identity-manager
    app.kubernetes.io/part-of: ztwim-vault-demo
spec:
  # Recommended: match the cluster apps domain (immutable once set)
  trustDomain: "${TRUST_DOMAIN}"
  clusterName: "${CLUSTER_NAME}"
  bundleConfigMap: spire-bundle
