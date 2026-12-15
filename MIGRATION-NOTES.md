# Part 4: GitLab CI -> GitHub Actions migration notes

New pipeline: [`.github/workflows/ci.yml`](.github/workflows/ci.yml). Legacy kept for reference in `ci/legacy.gitlab-ci.yml`.
Green runs: https://github.com/defa-ekky1073/elsa-devops-takehome/actions

## What I changed from the legacy pipeline, and why

| Legacy practice | New pipeline | Why |
|---|---|---|
| AWS key + secret hardcoded in `variables:` (even if docs examples, the pattern is the problem) | No cloud credentials in CI at all. GHCR push uses the built-in short-lived `GITHUB_TOKEN`. A custom Semgrep rule fails the build on any `AKIA...` key. | Secrets in the repo are an instant leak; nothing in this pipeline needs AWS. If it did: OIDC role assumption, no stored keys. |
| `sonar_check` with `allow_failure: true`, old scanner 4.6, `only: master` | **Semgrep** with `--error`: any finding fails the job; `build` `needs` it. Runs on PRs and main. | A scan that cannot fail is decoration. Evidence the gate bites: run [49468954597](https://github.com/defa-ekky1073/elsa-devops-takehome/actions/runs/49468954597) failed on 12 real findings (mutable action tags, dynamic urllib) and I fixed them instead of suppressing. |
| `npm test \|\| echo "tests flaky, continuing"` | Tests run bare; a failing test fails the pipeline. | The `\|\| echo` made the stage always green. Flaky tests should be fixed or quarantined visibly, not hidden. |
| Image tagged only `latest`; `docker login -p` (password in process list / logs) | Tagged with the full git SHA (+ `main`); `docker/login-action` with `GITHUB_TOKEN` via stdin. | `latest` is not reproducible or rollback-able. The ArgoCD chart pins the SHA. |
| `docker:20.10-dind` privileged service | `docker/build-push-action` + Buildx (multi-arch amd64/arm64, SBOM + provenance attestations). | No privileged DinD; reviewer machines may be arm64. |
| (none) image scan | **Trivy** gate (HIGH/CRITICAL, `exit-code 1`) on the image **before** it is pushed. | Only scanned images reach the registry. It already caught vulnerable pip/setuptools and glibc/openssl in my first image (runs [49469189193](https://github.com/defa-ekky1073/elsa-devops-takehome/actions/runs/49469189193), [49469523663](https://github.com/defa-ekky1073/elsa-devops-takehome/actions/runs/49469523663)); fixed in the Dockerfile. |
| `deploy_prod`: `kubectl set image` with a kubeconfig echoed into `/tmp`, `when: manual` | Removed from CI. Deploy is GitOps: ArgoCD syncs `charts/quote-api`; a release is a commit that bumps `image.tag`. | No cluster credentials in CI, and Git is the audit trail. |
| Unpinned images/tools (`node:16`, `docker:20.10`, `kubectl:1.24`) | Every third-party action pinned to a **commit SHA** (with version comment); `permissions: contents: read` by default, `packages: write` only on build jobs. | Mutable tags are a supply-chain risk (Semgrep flags them). |
| `only: master` | Triggers on PRs and pushes to `main`; push to GHCR only on `main`; `concurrency` cancels superseded runs. | PRs get test+scan feedback without publishing. |

## Later hardening of the new pipeline
- Semgrep runs from a **pinned image (version + digest)** over the whole repo; only assessor-provided files and the intentionally broken manifest are excluded.
- **Both architectures** (amd64, arm64) are built, scanned with Trivy and cached before anything is pushed; the final multi-arch push reuses those cached layers.
- The toolbox image is published through the same flow: binaries verified against publisher SHA256 files at build time, a hard Trivy gate on OS packages, and a report-only scan of the bundled third-party Go binaries (fixes there need upstream releases).
- `cancel-in-progress` no longer cancels builds on `main`, so every commit's SHA image is published.

## Other problems I found in the legacy file
- **`kubectl set image ...:latest` is a no-op**: setting the same image string leaves the pod template unchanged, so Kubernetes does not roll out. The old deploy could report success without deploying a new build. Another reason for immutable SHA tags.
- **`only: master` on the test and scan jobs** means merge requests got no feedback, only the default branch did.
- **`sonar.login`** is the deprecated token parameter in recent SonarQube versions, and scanner 4.6 is long out of support.
- **`bitnami/kubectl:1.24`**: the Kubernetes version is far out of support, and (from memory, not re-checked) Bitnami withdrew its free public image catalogue in 2025, so this reference may not even pull.
- **Test stage targets Node** (`npm install`, `node:16`); the new service is Python, so the equivalent hard-failing test step is `python -m unittest`.

## Migrating the GitLab variables/secrets for a real project
1. **Inventory** with `Settings > CI/CD > Variables`: classify as secret / config / per-environment; note masked/protected flags.
2. **Config (non-secret)** (`AWS_DEFAULT_REGION`, `IMAGE_NAME`) -> GitHub **Variables** (or workflow `env:`).
3. **Cloud access** (`AWS_ACCESS_KEY_ID/SECRET`) -> do **not** copy. Create an IAM role trusted by GitHub's OIDC provider, scoped to the repo/branch/environment, and use `aws-actions/configure-aws-credentials` with `role-to-assume`. Treat the old keys as leaked: rotate, then delete them and scrub Git history.
4. **Real secrets** (`SONAR_TOKEN`, registry creds) -> **Environment** secrets (protected per environment), not repo-wide. Registry creds are replaced by `GITHUB_TOKEN`.
5. **`KUBECONFIG_CONTENT`** -> not migrated: replaced by ArgoCD (pull-based). For anything that must reach a cluster, use OIDC + short-lived credentials.
6. **`when: manual` prod deploy** -> a GitHub **Environment** `production` with required reviewers (or an ArgoCD manual-sync/promotion PR).
7. Run old and new pipelines in parallel for a sprint, compare, then disable the GitLab one. Rotate every secret that lived in GitLab at cutover.
