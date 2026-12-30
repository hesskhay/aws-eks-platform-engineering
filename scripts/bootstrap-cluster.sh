#!/usr/bin/env bash

set -euo pipefail

CLUSTER_NAME="${1:-marketplace-recovery}"
CONTEXT="kind-${CLUSTER_NAME}"

cd "$(dirname "${BASH_SOURCE[0]}")/.."

echo "===== Checking required tools ====="

for tool in docker kind kubectl helm; do
    command -v "$tool" >/dev/null || {
        echo "Missing required tool: $tool"
        exit 1
    }
done

docker info >/dev/null

echo "===== Provisioning Kubernetes cluster ====="

if kind get clusters | grep -Fxq "$CLUSTER_NAME"; then
    echo "Cluster already exists"
    kind export kubeconfig --name "$CLUSTER_NAME"
else
    kind create cluster \
        --name "$CLUSTER_NAME" \
        --config kubernetes/cluster/kind-config.yaml \
        --wait 5m
fi

kubectl config use-context "$CONTEXT"

kubectl --context "$CONTEXT" get --raw='/readyz'

k() {
    kubectl --context "$CONTEXT" "$@"
}

echo "===== Building application images ====="

docker build \
    --no-cache \
    --pull \
    --provenance=false \
    -t marketplace-products:v2 \
    application/

# Temporary lab-only version tagging
docker tag marketplace-products:v2 marketplace-products:v1

echo "===== Loading images into Kubernetes ====="

kind load docker-image \
    marketplace-products:v1 \
    marketplace-products:v2 \
    --name "$CLUSTER_NAME"

echo "===== Creating namespaces ====="

for ns in marketplace-dev marketplace-production \
          frontend monitoring unauthorized; do

    k create namespace "$ns" \
        --dry-run=client -o yaml | k apply -f -
done

echo "===== Restoring application Secret ====="

if ! k get secret products-secret -n marketplace-dev \
    >/dev/null 2>&1; then

    k create secret generic products-secret \
        -n marketplace-dev \
        --from-literal=DB_USERNAME=marketplace_lab \
        --from-literal=DB_PASSWORD=lab-only-password
fi

echo "===== Restoring NetworkPolicies ====="

k apply -k security/networkpolicies

echo "===== Installing Metrics Server ====="

helm repo add metrics-server \
    https://kubernetes-sigs.github.io/metrics-server/ \
    --force-update

helm repo update metrics-server

helm upgrade --install metrics-server \
    metrics-server/metrics-server \
    --kube-context "$CONTEXT" \
    --version 3.13.0 \
    --namespace kube-system \
    -f helm/metrics-server/values.yaml \
    --wait \
    --timeout 5m

k wait --for=condition=Available \
    apiservice/v1beta1.metrics.k8s.io \
    --timeout=180s

echo "===== Deploying development workloads ====="

k apply -k kubernetes/overlays/dev

echo "===== Deploying production workloads ====="

k apply -k kubernetes/overlays/production

echo "===== Restoring RBAC ====="

k apply -k security/rbac

echo "===== Installing Traefik ====="

helm repo add traefik \
    https://traefik.github.io/charts \
    --force-update

helm repo update traefik

helm upgrade --install traefik traefik/traefik \
    --kube-context "$CONTEXT" \
    --version 43.4.0 \
    --namespace traefik \
    --create-namespace \
    -f helm/traefik/values.yaml \
    --wait \
    --timeout 5m

echo "===== Verifying application deployments ====="

k rollout status deployment/products \
    -n marketplace-dev --timeout=180s

k rollout status deployment/products \
    -n marketplace-production --timeout=180s

k rollout status deployment/traefik \
    -n traefik --timeout=180s

echo "===== Cluster status ====="

k get nodes
k get deployments -A
k get ingress -A
k get networkpolicies -A

echo "===== Cluster bootstrap completed ====="
