# Part 7: Ops answers

## 1. EKS 1.33 -> 1.35, zero downtime
EKS only moves one minor version at a time, so I'd do this twice (1.33 -> 1.34, then 1.34 -> 1.35), in the same order each time:
1. **Check first.** Scan for removed APIs (EKS upgrade insights, `pluto`), read the release notes, check addon compatibility and free IPs per subnet, and rehearse in non-prod. The control plane can't be rolled back, so this is where the time goes.
2. **Control plane.** The API stays up during it.
3. **Addons**, one at a time, checking networking and DNS after each: `vpc-cni`, `kube-proxy`, `coredns`, then the EBS/EFS CSI drivers.
4. **Nodes.** A new node group or AMI on the new version, then cordon and drain with PDBs respected, new nodes up before old ones go.

**Top 3 risks:** (1) a removed API or changed behaviour breaks a controller or manifest; the scan and staging run catch it. (2) Node rotation causes downtime: single-replica workloads, missing or too-tight PDBs, EBS volumes tied to one AZ. (3) An addon mismatch, especially `vpc-cni` or `coredns`, breaks networking or DNS for the whole cluster.

*Honest note:* I haven't owned a version upgrade end to end. At Quipper I ran workloads on large EKS clusters and troubleshot the EKS-based CI runner controller. This is the plan I'd follow and rehearse first.

## 2. Spot reclaim alert storms without missing real node failures
I'd page on impact, not on a node disappearing.
- **Treat reclaim as normal.** Node Termination Handler or Karpenter's interruption handling drains the node on the 2-minute warning. I'd label the spot pool and keep it out of node-health pages.
- **Page on what users feel:** SLO burn rate (fast and slow windows), replicas unavailable for a sustained period, pods Pending for 10+ minutes, and any on-demand or system node `NotReady`.
- **Spot node problems go to Slack or a ticket**, with a long `for:` and a pool-level condition (for example, more than X% of the spot pool unhealthy for 10 minutes), not one alert per node. In Alertmanager, group by node pool and inhibit per-node alerts while the pool alert fires.
- **Real failures still page.** Losing on-demand nodes or replicas trips the impact alerts, and a synthetic probe covers monitoring itself breaking.

## 3. Cloudflare in front of a marketing site, LCP 5s on mobile
Cloudflare doesn't cache HTML by default, so I'd check that first.
1. **Headers.** `curl -sI` the page twice and read `cf-cache-status`: `DYNAMIC` means not eligible, `MISS` then `HIT` means it works, `BYPASS` means a rule or cookie skipped it. Also read `cache-control`, `set-cookie`, `vary` and `age`.
2. **Rules.** Is there a Cache Rule making HTML eligible, with an Edge TTL? Is anything bypassing on cookies or splitting the cache key with query strings like `utm_*`?
3. **Origin.** `no-store`, `private`, a `Set-Cookie` on anonymous pages, or `Vary: Cookie` stop or split caching. I'd fix them at the origin, or override with a rule that strips them for anonymous visitors and bypasses only for logged-in cookies.
4. **Where the time goes.** Compare TTFB on a HIT and a MISS. If a HIT is still slow, caching isn't the problem, so I'd look at the LCP element (usually a hero image) and render-blocking scripts.
5. **Validate** with HITs from a few locations and field LCP from RUM (CrUX takes about 28 days). Purge on publish so a long TTL is safe.

## 4. Application secrets on EKS: two approaches, one pick
- **A. External Secrets Operator + AWS Secrets Manager.** AWS holds the secret and ESO (via Pod Identity or IRSA) syncs it into a Kubernetes Secret. Good: one source across clusters, rotation, IAM and CloudTrail audit, nothing in Git. Bad: AWS dependency, per-secret cost, and the Secret sits in etcd (enable KMS encryption).
- **B. Sealed Secrets.** Encrypted manifests live in Git. Good: simple and fully GitOps. Bad: each cluster has its own key, so every secret is re-sealed per cluster, key backup and rotation are manual, and there is no central audit.

**I'd pick A** for a startup with several production clusters: one source of truth and IAM-based access beat re-sealing per cluster, and it is less work for a small team. Guardrails: a `SecretStore` per namespace scoped to a path prefix, least-privilege IAM, and a reloader so pods restart on rotation. At eFishery I migrated our secrets from Bitbucket to HashiCorp Vault, and the same principles apply.
