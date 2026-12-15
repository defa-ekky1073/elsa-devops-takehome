# Part 7: Ops answers

## 1. EKS 1.33 -> 1.35, zero downtime
EKS only upgrades the control plane one minor at a time, so this is two passes (1.33->1.34->1.35), each in this order:
1. **Pre-flight:** EKS upgrade insights + `pluto`/`kubent` for removed APIs; read the release notes for both versions; check addon version compatibility; confirm free IPs per subnet; workloads have >=2 replicas, PDBs, and sane `topologySpread`; test the whole path in a non-prod cluster first.
2. **Control plane** (API stays available; no rollback afterwards, which is why step 1 matters).
3. **Core addons** to a version compatible with the new minor, in order: `vpc-cni`, `kube-proxy`, `coredns`, then EBS/EFS CSI drivers. One at a time, watching pod networking and DNS between each.
4. **Nodes:** new node group/AMI at the new version (managed node group rolling update, or Karpenter drift), cordon + drain respecting PDBs, surge before terminate. Kubelet may lag the control plane within the supported skew, which lets me upgrade nodes after the control plane without a hard dependency.
5. Post-checks: SLO dashboards, error rate, pending pods; then the second minor.

**Top 3 risks:** (a) removed/changed APIs or behaviours breaking a controller or manifest (mitigated by the scan + staging run); (b) node rotation causing disruption: missing/over-tight PDBs, single-replica workloads, EBS volumes pinned to one AZ, or an AMI family change (e.g. to AL2023); (c) addon incompatibility, especially `vpc-cni`/`coredns`, which breaks pod networking or DNS cluster-wide. *Honest note:* I have not owned an EKS minor upgrade end to end; this is the plan I would follow and rehearse, not a war story.

## 2. Spot reclaim alert storms without missing real node failures
Alert on impact, not on the node symptom.
- **Handle reclaim as an expected event:** use AWS Node Termination Handler / Karpenter interruption handling so the node is cordoned and drained on the 2-minute notice, and exclude those nodes from node-health alerts (label the spot pool).
- **Page only on user impact or real capacity loss:** SLO burn-rate alerts (multi-window), `kube_deployment_status_replicas_unavailable` for a sustained period, pods Pending > 10 min (capacity/spot shortage), and the on-demand/system pool node `NotReady`.
- **Spot nodes:** `KubeNodeUnreachable`/`NotReady` goes to a ticket or Slack channel, not the pager, with a long `for:` and an aggregate condition (e.g. more than X% of the spot pool unhealthy for 10 min) instead of per node.
- **Alertmanager hygiene:** `group_by: [cluster, nodepool]`, `group_wait`, and inhibit rules (suppress per-node alerts while a pool-level alert fires).
- **Not missing real failures:** control-plane/on-demand node failures and anything that causes replica loss still page via the impact alerts, and a synthetic probe covers the case where monitoring itself is affected.

## 3. Cloudflare in front of a marketing site, LCP 5s on mobile
1. **Confirm the suspicion:** `curl -sI https://site/ -H 'User-Agent: <mobile UA>'` twice; read `cf-cache-status` (`DYNAMIC` = not eligible, `MISS` then `HIT` = working, `BYPASS`), `age`, `cache-control`, `set-cookie`, `vary`. Cloudflare does not cache HTML by default.
2. **Rules:** check Cache Rules/Page Rules: is there a "Cache Eligibility: eligible" rule for HTML, with Edge TTL set (or "respect origin")? Is anything bypassing on cookies or query strings (utm_*, fbclid fragmenting the cache key)?
3. **Origin headers:** `no-store`/`private`, a `Set-Cookie` on anonymous pages, or `Vary: User-Agent/Cookie` all prevent or fragment caching. Fix at the origin (CMS/plugin config) or override with a rule that strips them for anonymous traffic; bypass only for logged-in/admin cookies.
4. **Origin performance:** compare TTFB on a HIT vs a MISS. If a MISS is slow, caching helps; if a HIT is still slow, the cause is elsewhere.
5. **Do not stop at HTML:** inspect the LCP element (usually a hero image) in Lighthouse/WebPageTest on a throttled mobile profile and in field data (CrUX/RUM): image size/format (AVIF/WebP), `fetchpriority`/preload, render-blocking CSS/JS, third-party scripts. Consider Tiered Cache, Early Hints, and image resizing.
6. **Validate:** HITs from several PoPs, then field LCP p75 (CrUX takes about 28 days to move; use RUM for a faster signal). Add a purge-on-publish step so a long TTL is safe.

## 4. Application secrets on EKS: two approaches, one pick
- **A. External Secrets Operator + AWS Secrets Manager** (or SSM Parameter Store): the secret's source of truth is AWS; ESO (using EKS Pod Identity/IRSA) syncs it into a Kubernetes Secret. Pros: one place per secret across clusters, rotation, IAM policy + CloudTrail audit, nothing sensitive in Git. Cons: AWS dependency, per-secret cost, the synced Secret lives in etcd (enable KMS envelope encryption).
- **B. Sealed Secrets** (encrypted manifests in Git): Pros: simple, fully GitOps, no external service. Cons: each cluster has its own key, so each secret is re-sealed per cluster; rotation and key backup are manual; no central audit.

**Pick A** for a startup with several production clusters: a single source of truth and IAM-based access beat re-sealing the same secret per cluster, and it needs less operational care from a small team. Guardrails: per-namespace `SecretStore` scoped to a path prefix, least-privilege IAM, short refresh interval plus a reloader for rollouts, and never put values in Helm values or CI logs. (I have used HashiCorp Vault for this at eFishery; the same principles apply.)
