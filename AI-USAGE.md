# AI usage

## Tools and what they did
- **Claude Code (Sonnet 5.5)** did most of the typing: the service and tests, Dockerfile, Helm chart, compose harness and scripts, the GitHub Actions workflow, the Part 3 fixes, and first drafts of the docs and `OPS-ANSWERS.md`.
- **Google Antigravity (Gemini 4 Hydrogen)** did most of the reviews: checked the repo context, audited the whole repo, ran static checks (`helm lint`, `helm template`, `bash -n`), filed GitHub issues #1–#4 for gaps Claude missed, and re-audited `main` against issue #5 (posting follow-up observations on #5).

## Prompts that moved things forward
1. "Check `ASSIGNMENT - DevOps.md` and it's following `devops-takehome-package.zip`, understand the context" followed by "Let's do part 4 for now": the agent read the assignment and provided files, and proposed a time-boxed order (service first because CI needs it).
2. Review instruction, applied throughout: fix what the gates flag instead of suppressing it, and only document behaviour that was actually observed (this led to re-running the Part 3 symptoms step by step).
3. Audit loop in Antigravity ("Understand this project, and audit it" -> "Create issue..." -> "check on #5 and re-audit the repo"): turned the post-build audit into issues #1–#4, verified the fixes on `main` after #5, and surfaced follow-up items (such as the silent loop timeout in `scripts/20-deploy.sh` and `kube-system`-wide NetworkPolicy ingress).

## Where the AI was wrong or suboptimal (and how it was caught)
- **Insecure first CI workflow.** The first version used mutable action tags (`@v4`) and a `urllib` call in the tests. My own Semgrep gate failed the run (12 findings). Fix: pinned every action to a commit SHA and rewrote the test helper with `http.client`. The gate worked as intended.
- **Vulnerable first image.** Trivy blocked the image twice: vendored dependencies inside `pip`/`setuptools` in the base image, then unpatched glibc/openssl. Fix: remove pip/setuptools (the app has no dependencies) and `apt-get upgrade` at build time.
- **Wrong action tag.** The AI first pinned `trivy-action@0.28.0`; the tag did not resolve to a commit. I resolved SHAs via the GitHub API and moved to the current release, pinned by SHA.
- **Unverified troubleshooting write-up.** The first `TROUBLESHOOTING.md` described symptoms (`ImagePullBackOff`, `nginx -T` output) that had not actually been observed. I re-ran the broken manifest, fixing one bug at a time, and found the image-tag bug is masked by the ConfigMap bug (kubelet mounts volumes before pulling). The doc now reflects what happened. I also tested the DNS egress rule: it is not required on k3s, which the doc now says.
- **Script bug.** The reclaim-drill victim-selection pipeline exited early under `set -e`/`pipefail`; found on the first run and rewritten as a plain loop. The curl loop also triggered the HPA (3 -> 6 replicas), so I slowed it down.

- **An audit suggested an invalid fix.** After the first version, I had Google Antigravity (Gemini 4 Hydrogen) audit the repo and file four issues (#1–#4). Issue 3 recommended `nodeTaintsPolicy: Respect`. The API server rejects it (valid values are `Honor` and `Ignore`); ArgoCD showed the sync error on a fresh cluster and the app was Degraded until I fixed it. The underlying problem was real (I reproduced the third replica stuck Pending with both spot nodes cordoned) and the fix is verified. Similarly, issue 1 predicted dropped requests during drains; my A/B test did not show any, so the README says so instead of claiming a fix. Also during the Antigravity audit, local `unittest` (loopback sockets) and local `semgrep` (trust anchors) could not run inside its sandbox, so runtime and Semgrep verification relied on CI and my own local runs.
- **Test harness mistakes.** My first load test used an unbounded request generator, and the second used the host ingress path; k3d's nginx load balancer then produced false failures (`no live upstreams`). I found the cause in its logs and moved the measurement inside the cluster.
- **A real bug I had missed:** the CPU burn used `process_time()`, so under 8 concurrent requests each only burned about 32 ms instead of 100 ms. Measured, fixed with `thread_time()`, regression test added.

## Verification I did
Ran the full path locally from a clean cluster; `verify.sh` prints PASS; drill returned 128/128 HTTP 200 while a spot node was drained; CI green with the image publicly pullable anonymously from GHCR; `helm lint`; `semgrep` locally and in CI.
