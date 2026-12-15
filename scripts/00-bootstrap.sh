#!/usr/bin/env bash
# Create (or reuse) the k3d cluster, write a kubeconfig to /kube, label/taint nodes.
set -euo pipefail
CLUSTER=elsa
HOST_PORT="${HOST_PORT:-8080}"

if ! k3d cluster list "$CLUSTER" >/dev/null 2>&1; then
  echo ">> creating k3d cluster $CLUSTER (1 server, 4 agents) on host port $HOST_PORT"
  k3d cluster create "$CLUSTER" \
    --servers 1 --agents 4 \
    --network k3d-elsa \
    --port "${HOST_PORT}:80@loadbalancer" \
    --k3s-arg "--tls-san=k3d-${CLUSTER}-serverlb@server:*" \
    --wait
else
  echo ">> cluster $CLUSTER already exists, reusing"
  k3d cluster start "$CLUSTER" >/dev/null 2>&1 || true
fi

mkdir -p /kube
k3d kubeconfig get "$CLUSTER" > /kube/config
# From inside the compose network the API is reached through the k3d load balancer.
kubectl config set-cluster "k3d-${CLUSTER}" --server="https://k3d-${CLUSTER}-serverlb:6443" >/dev/null
chmod 600 /kube/config

echo ">> waiting for nodes"
kubectl wait --for=condition=Ready node --all --timeout=180s

# Provided script, run unmodified. Idempotent (--overwrite).
sh /workspace/troubleshoot/prepare.sh
