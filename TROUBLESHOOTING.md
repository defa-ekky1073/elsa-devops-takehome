# Part 3: Troubleshooting `troubleshoot/broken-app.yaml`

Fixed manifest: [`troubleshoot/fixed-app.yaml`](troubleshoot/fixed-app.yaml). Run `scripts/30-troubleshoot.sh`.
Rules respected: `default-deny` NetworkPolicy kept (allow rules added); node labels/taints untouched (`verify.sh` checks both).

All commands below were run inside the toolbox: `docker exec -it elsa-toolbox bash`.

First look (every workload stuck):

```bash
kubectl get pods -n troubleshoot -o wide      # all Pending, no node assigned
kubectl get svc,endpoints -n troubleshoot     # web-svc has <none> endpoints
```

## 1. `web` Pending: memory request 16Gi
- **Symptom:** pods `Pending`, never scheduled.
- **Diagnose:** `kubectl describe pod -n troubleshoot -l app=web | grep -A5 Events` ->
  `0/5 nodes are available: ... 4 Insufficient memory`.
- **Root cause:** `requests.memory: 16Gi` (and limit 16Gi) for an nginx serving one static file; no node has that.
- **Fix:** requests 32Mi / limits 64Mi (nginx static serving needs a few MB).

## 2. `web` bad image tag
- **Symptom:** once schedulable, `ErrImagePull` / `ImagePullBackOff`.
- **Diagnose:** `kubectl describe pod -n troubleshoot -l app=web` shows "manifest for nginx:1.25.99 not found".
- **Root cause:** tag `nginx:1.25.99` does not exist.
- **Fix:** `nginx:1.27-alpine` (a real, pinned minor tag; not `latest`).

## 3. `web` probes on the wrong port
- **Symptom:** container starts then restarts; readiness never true.
- **Diagnose:** `kubectl describe pod` -> `Liveness probe failed: ... connection refused :8080`; `kubectl exec ... -- nginx -T | grep listen` shows nginx listens on 80.
- **Root cause:** probes target 8080 but nginx listens on 80 (`containerPort: 80`).
- **Fix:** probes use port 80.

## 4. `web` mounts a ConfigMap that does not exist
- **Symptom:** pod stuck `ContainerCreating`, event `MountVolume.SetUp failed ... configmap "web-conf" not found`.
- **Diagnose:** `kubectl get cm -n troubleshoot` shows `web-config`, not `web-conf`.
- **Root cause:** typo in the volume's `configMap.name`.
- **Fix:** `web-config`.

## 5. `web-svc` selects nothing
- **Symptom:** `kubectl get endpoints web-svc -n troubleshoot` -> `<none>` even with healthy pods.
- **Diagnose:** `kubectl get pods -n troubleshoot --show-labels` (label is `app=web`) vs `kubectl get svc web-svc -o jsonpath='{.spec.selector}'` (`app=webapp`).
- **Root cause:** selector `app: webapp` matches no pod; also `targetPort: 8080` while the container serves on 80.
- **Fix:** selector `app: web`, `targetPort: 80`.

## 6. `ai-inference` cannot land on the GPU node
- **Symptom:** `Pending`; event: `1 node(s) had untolerated taint {nvidia.com/gpu: true}, 4 node(s) didn't match Pod's node affinity/selector`.
- **Diagnose:** `kubectl get nodes -L acme.io/node-type` and `kubectl describe node <gpu-node> | grep Taints`.
- **Root cause (two independent bugs):** (a) `nodeSelector: node-type: gpu` uses a label that does not exist (the real one is `acme.io/node-type`); (b) no toleration for `nvidia.com/gpu=true:NoSchedule`.
- **Fix:** `nodeSelector: acme.io/node-type: gpu` + a toleration (`key nvidia.com/gpu, operator Equal, value "true", effect NoSchedule`). The node itself is untouched.

## 7. Default-deny blocks the traffic path
- **Symptom:** everything else healthy but the smoke job fails: `curl: (7) Failed to connect to web-svc...`.
- **Diagnose:** `kubectl get netpol -n troubleshoot` shows only `default-deny` (all pods, Ingress+Egress). `kubectl logs job/smoke-test -n troubleshoot`.
- **Root cause:** deny-all with no allow rules.
- **Fix (least privilege, policy kept):**
  - `allow-web-ingress-from-smoke`: `web` pods accept TCP/80 only from pods labelled `app=smoke-client`.
  - `allow-smoke-egress`: smoke client may reach `app=web` on TCP/80 and cluster DNS (kube-dns, port 53).
- **Verified:** I deleted both allow policies -> `verify.sh` FAIL (curl 7); re-applied -> PASS.
  Honest note: removing only the DNS egress rule did **not** break the smoke test on this k3s (kube-router) cluster, so DNS egress is not strictly required here. I kept it because the default-deny covers egress and a stricter CNI (Calico/Cilium) would need it.

## Result
`scripts/30-troubleshoot.sh` -> `PASS` (all 7 verifier steps).
