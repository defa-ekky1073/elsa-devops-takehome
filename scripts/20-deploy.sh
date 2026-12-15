#!/usr/bin/env bash
# Install ArgoCD, then deploy quote-api ONLY through an ArgoCD Application
# that syncs charts/quote-api from the public Git repo. Idempotent.
set -euo pipefail

# Allow running from the host too ("run scripts one by one"): re-exec inside the toolbox.
if [ ! -f /.dockerenv ]; then exec docker exec -t elsa-toolbox bash "/workspace/scripts/$(basename "$0")" "$@"; fi

ARGOCD_VERSION="${ARGOCD_VERSION:-v3.6.6}"
cd /workspace

echo ">> pinning the Traefik ingress controller to on-demand capacity (so a spot drain cannot take the ingress down)"
kubectl apply -f argocd/traefik-on-demand.yaml
PINNED=""
for i in $(seq 1 60); do
  PINNED=$(kubectl -n kube-system get deploy traefik -o jsonpath='{.spec.template.spec.nodeSelector.acme\.io/capacity}' 2>/dev/null || true)
  [ "$PINNED" = on-demand ] && break
  sleep 3
done
[ "$PINNED" = on-demand ] || { echo "Traefik did not pick up the on-demand nodeSelector (HelmChartConfig not reconciled)" >&2; kubectl -n kube-system get helmchart,helmchartconfig,job 2>&1 | tail -15 >&2; exit 1; }
kubectl -n kube-system rollout status deploy/traefik --timeout=180s

kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f - >/dev/null
echo ">> installing ArgoCD ${ARGOCD_VERSION}"
# server-side apply: some ArgoCD CRDs exceed the client-side annotation size limit
kubectl apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml" >/dev/null
kubectl -n argocd rollout status deploy/argocd-server --timeout=300s
kubectl -n argocd rollout status deploy/argocd-repo-server --timeout=300s
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s

echo ">> applying ArgoCD Application (GitOps source: this repo, charts/quote-api)"
kubectl apply -f argocd/quote-api-app.yaml

echo ">> waiting for Application to be Synced + Healthy"
for i in $(seq 1 90); do
  S=$(kubectl -n argocd get app quote-api -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || true)
  [ "$S" = "Synced/Healthy" ] && break
  sleep 4
done
echo "   app status: $S"
[ "$S" = "Synced/Healthy" ] || { kubectl -n argocd get app quote-api -o yaml | tail -40; exit 1; }

kubectl -n quote-api rollout status deploy/quote-api --timeout=180s
echo ">> pod placement"
kubectl -n quote-api get pods --no-headers -o custom-columns='N:.metadata.name,S:.status.phase,NODE:.spec.nodeName' | awk '{printf "  %-32s %-9s %s\n", $1, $2, $3}'
echo ">> ingress check (inside compose network; from your host use http://localhost:${HOST_PORT:-8080}/api/quote)"
for i in $(seq 1 30); do
  curl -fsS "http://k3d-elsa-serverlb/api/quote" && echo && exit 0
  sleep 2
done
echo "ingress did not answer" >&2; exit 1
