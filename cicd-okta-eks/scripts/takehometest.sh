#!/usr/bin/env bash
# takehometest.sh — post-deploy health checks for Okta + EKS pipeline
set -euo pipefail

ENVIRONMENT=${1:-staging}
CLUSTER_NAME="${ENVIRONMENT}-eks-cluster"

echo "Running smoke tests for: $ENVIRONMENT"
echo "────────────────────────────────────"

# ── Check 1: EKS cluster is active ────────────────────
echo "Checking EKS cluster status..."
CLUSTER_STATUS=$(aws eks describe-cluster \
  --name "$CLUSTER_NAME" \
  --query "cluster.status" \
  --output text)

if [[ "$CLUSTER_STATUS" != "ACTIVE" ]]; then
  echo "❌ EKS cluster status is: $CLUSTER_STATUS (expected ACTIVE)"
  exit 1
fi
echo "✅ EKS cluster is ACTIVE"

# ── Check 2: Nodes are Ready ───────────────────────────
echo "Checking node group health..."
NODE_STATUS=$(aws eks describe-nodegroup \
  --cluster-name "$CLUSTER_NAME" \
  --nodegroup-name "${ENVIRONMENT}-node-group" \
  --query "nodegroup.status" \
  --output text)

if [[ "$NODE_STATUS" != "ACTIVE" ]]; then
  echo "❌ Node group status is: $NODE_STATUS (expected ACTIVE)"
  exit 1
fi
echo "✅ Node group is ACTIVE"

# ── Check 3: OIDC provider exists ─────────────────────
echo "Checking OIDC provider..."
OIDC_ISSUER=$(aws eks describe-cluster \
  --name "$CLUSTER_NAME" \
  --query "cluster.identity.oidc.issuer" \
  --output text)

if [[ -z "$OIDC_ISSUER" ]]; then
  echo "❌ OIDC issuer not found on cluster"
  exit 1
fi
echo "✅ OIDC provider configured: $OIDC_ISSUER"

# ── Check 4: Okta identity provider is attached ───────
echo "Checking Okta OIDC identity provider on cluster..."
OKTA_IDP=$(aws eks list-identity-provider-configs \
  --cluster-name "$CLUSTER_NAME" \
  --query "identityProviderConfigs[?name=='okta'].name" \
  --output text)

if [[ -z "$OKTA_IDP" ]]; then
  echo "❌ Okta identity provider not found on cluster"
  exit 1
fi
echo "✅ Okta identity provider attached"

echo ""
echo "────────────────────────────────────"
echo "✅ All smoke tests passed for $ENVIRONMENT"
