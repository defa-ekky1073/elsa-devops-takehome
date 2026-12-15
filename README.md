# DevOps take-home: quote-api on a local multi-nodepool k3d cluster

Core (Parts 1-3 + docs) + **Part 4** (GitLab -> GitHub Actions) + **Part 7** (ops answers). Parts 5 and 6 were cut (see Design decisions).

## Quick start

```bash
git clone https://github.com/defa-ekky1073/elsa-devops-takehome.git && cd elsa-devops-takehome
docker compose up -d        # k3d cluster (1 server + 4 agents), nodes labelled/tainted, toolbox container
./scripts/run-all.sh        # deploy via ArgoCD -> reclaim drill -> troubleshooting PASS
curl http://localhost:8080/api/quote
```

Needs Docker (about 6 GB RAM free; images are multi-arch (amd64+arm64); I tested on arm64 only). No cloud account. Host port is `8080` (override: `HOST_PORT=9090 docker compose up -d`).

- Image: `ghcr.io/defa-ekky1073/quote-api:<git-sha>` (public, multi-arch). Toolbox: `ghcr.io/defa-ekky1073/devops-toolbox:latest`.
- CI: https://github.com/defa-ekky1073/elsa-devops-takehome/actions

## Architecture

```mermaid
flowchart LR
  subgraph host[Your machine]
    C[docker compose up -d]
    B[curl localhost:8080]
  end
  C --> BS[bootstrap container: k3d + prepare.sh]
  C --> TB[toolbox container: kubectl helm terraform k6 k3d]
  BS -->|creates| K
  TB -->|scripts/NN-*.sh bind-mounted| K
  subgraph K[k3d cluster k3d-elsa]
    direction TB
    LB[k3d load balancer :80 -> host :8080] --> TR[Traefik Ingress]
    subgraph argocd[ns argocd]
      AC[ArgoCD] 
    end
    subgraph nodes[Worker nodes]
      S1[agent-0 spot]
      S2[agent-1 spot]
      OD[agent-2 on-demand]
      G[agent-3 GPU tainted]
    end
    TR --> SVC[Service quote-api] --> PODS[quote-api pods x3..8 via HPA]
    PODS -.prefer.-> S1 & S2
    PODS -.>=1 always.-> OD
    AC -->|syncs charts/quote-api| PODS
  end
  GH[(GitHub repo: Helm chart)] --> AC
  CI[GitHub Actions: test, Semgrep, Trivy, build] --> GHCR[(GHCR image :git-sha)] --> PODS
  B --> LB
```

## Script reference (`./scripts`, bind-mounted into the toolbox)

| Script | What it does / when |
|---|---|
| `00-bootstrap.sh` | Runs automatically from `docker compose up`. Creates the k3d cluster (idempotent), writes kubeconfig, runs the provided `troubleshoot/prepare.sh` (labels/taints). |
| `20-deploy.sh` | Installs ArgoCD (pinned v3.6.6) and applies the `Application` that syncs `charts/quote-api` from this repo. Waits for Synced+Healthy, prints pod placement, curls the ingress. |
| `25-reclaim-drill.sh` | Drains the busiest spot node while a curl loop runs; shows rescheduling and that >=1 replica stays on on-demand; uncordons; fails if any request was not 200. |
| `30-troubleshoot.sh` | Applies `broken-app.yaml`, then `fixed-app.yaml`, then runs `verify.sh` (PASS). See `TROUBLESHOOTING.md`. |
| `run-all.sh` | Runs 20, 25, 30 in order (re-execs inside the toolbox if run from the host). |

Scripts `20`, `25` and `30` can be run one by one from the host (`./scripts/20-deploy.sh`); they re-exec inside the toolbox container.

Part 4 has no script: it is `.github/workflows/ci.yml` (see `MIGRATION-NOTES.md`).

## Design decisions and trade-offs

- **Stdlib-only Python service**: no dependencies means a tiny attack surface; `pip`/`setuptools` are removed from the runtime image (their vendored deps tripped the Trivy gate).
- **Placement**: hard node-affinity filter to `spot|on-demand` (keeps off the GPU node), soft weight-100 preference for spot, a hard topology spread on `acme.io/capacity` with `maxSkew: 2` (with 3 replicas all-on-spot is impossible, so >=1 lands on on-demand), and a *soft* (`ScheduleAnyway`) spread across hostnames. A hard per-node spread would leave pods Pending when a node is drained. `nodeTaintsPolicy: Honor` makes cordoned/tainted nodes drop out of the skew calculation: I reproduced that without it, cordoning both spot nodes left the third replica Pending (on-demand capped at `maxSkew`), and with it all 3 replicas run on the on-demand node. The same applies if the on-demand node is cordoned or removed: the constraint becomes vacuous and pods reschedule onto spot.
- **GitOps**: ArgoCD installed by script; the app is only ever created by an `Application`. A release is a commit that changes `image.tag` to a published git SHA (no `latest`).
- **Graceful termination**: SIGTERM fails `/readyz` first, then drains in-flight requests (non-daemon request threads + `server_close()`); the pod has a 5 s `preStop` sleep and a 30 s grace period. Honest note: an A/B test of old vs new (in-cluster load, drain of a spot node) showed 600/600 OK for both, so I could not reproduce request loss; this is defensive, and a unit test covers the readiness flip.
- **Pod hardening**: dedicated ServiceAccount with the token not mounted, and a NetworkPolicy allowing ingress only from the ingress controller namespace on 8080 and no egress.
- **HPA** (3-8, 60% CPU) and **PDB** (`minAvailable: 2`); the PDB is why a drain evicts pods one at a time.
- **Compose**: a one-shot `bootstrap` service creates the cluster through the host Docker socket (k3d agents are sibling containers on the `k3d-elsa` network); `toolbox` reaches the API at `k3d-elsa-serverlb:6443`.
- **Part 4 chosen** because it matches work I have done (CircleCI -> GitHub Actions migration). **Cut:** Part 5 (Karpenter/Cloudflare), Part 6 (k6/Prometheus/Grafana), the AWS production diagram, tracing bonus, cosign signing. Time budget: one working day.
- **Not done / honest limits:** actions are SHA-pinned but not auto-updated (no Dependabot config); no ingress TLS; the HPA in the drill is not load-tested (Part 6 not attempted).

## Notes on the provided files (handoff review)

Things I noticed while reading the handed-over files, and what I did:

- **`prepare.sh` and `kind`:** it picks worker nodes by testing the `node-role.kubernetes.io/control-plane` label for an empty value. k3s sets that label to `true`, so it works on k3d. `kind` sets it to an empty string, so a kind control-plane would be treated as a worker and labelled. Found by reading, not tested on kind. I kept the script unmodified (as instructed) and use k3d.
- **`prepare.sh` assigns roles by node order**, so which agent is spot/on-demand/GPU depends on node names sorting consistently. It is stable on k3d (`agent-0..3`) and the scripts never hardcode node names.
- **`verify.sh` reads `endpoints`**, an API deprecated since Kubernetes 1.33 in favour of EndpointSlices. It still works on the k3s version used here; left as is.
- **`legacy.gitlab-ci.yml` assumes a Node.js app** (`npm install`, `node:16`), but the assignment lets us pick the language. I wrote the service in Python, so the test job runs `unittest` instead; see `MIGRATION-NOTES.md`.
- **Hardcoded AWS example keys** in the legacy file are redacted in this repo's copy so secret scanners stay quiet.

## Troubleshooting on your machine

1. **Port 8080 busy** -> `HOST_PORT=9090 docker compose up -d` (re-create the cluster: `docker exec elsa-toolbox k3d cluster delete elsa && docker compose up -d`).
2. **Docker socket / Docker Desktop** must expose `/var/run/docker.sock` (default). On Linux you may need your user in the `docker` group. Give Docker >= 6 GB RAM, otherwise pods stay Pending/OOM.
3. **Heavy parallel load through `localhost:8080`** can trip k3d's own nginx load balancer: it lists every node (including the tainted GPU node, which runs no ingress listener) as an upstream with `max_fails=1`, so refused connections disable upstreams for 10 s at a time (`no live upstreams` in `docker logs k3d-elsa-serverlb`). Load-test from inside the cluster against the Service instead.
4. **Ingress on spot capacity.** k3s runs Traefik as a single replica on any node. In an earlier version of the drill it landed on the spot node being drained, so the ingress went down and the curl loop failed even though all quote-api replicas were fine. `argocd/traefik-on-demand.yaml` (applied by `scripts/20-deploy.sh`) pins Traefik to on-demand capacity. In production I would also run 2+ ingress replicas with a PDB.
4. **Behind a proxy / no internet**: ArgoCD manifests and the chart are pulled from GitHub; the cluster needs outbound HTTPS.
5. Reset everything: `docker exec elsa-toolbox k3d cluster delete elsa; docker compose down -v`.
