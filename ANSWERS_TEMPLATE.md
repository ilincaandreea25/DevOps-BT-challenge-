# Candidate Submission - DevOps Technical Challenge (60 minutes)

**Candidate Name:** MARIN ILINCA-ANDREEA  
**Date & Time:** 2/12/2026  

---

## Task 1: Code Review & Anti-Pattern Analysis (15 min)

> **Requirement:** Identify a minimum of 10 distinct issues across `Dockerfile`, `deployment.yaml`, `values.yaml`, and `pipeline.yaml` (bonus: `argocd/application.yaml`).
> For each issue, provide:
> 1. Why it is a problem
> 2. Production impact
> 3. Proposed remediation

---

### Issue #0 — Duplicate configuration and parallel build and deployment paths

- **File & Line(s):** `pipeline.yaml` and `values.yaml` at the repository root (entire files).
- **Category:** CI/CD / GitOps
- **Why it is a problem:** GitHub Actions discovers its workflow in `.github/workflows/pipeline.yaml`, and the Helm chart uses `helm/app-chart/values.yaml` by default. The root `pipeline.yaml` is outside GitHub Actions' workflow directory. The root `values.yaml` is optional and is loaded only when explicitly supplied, for example with `helm template -f ./values.yaml`.
- **Production impact:** Duplicate files can drift. A change to a root copy alone may leave the active workflow or the default Helm deployment unchanged.
- **Decision for this submission:** Keep both root files because the interview challenge references them. Use `.github/workflows/pipeline.yaml` and `helm/app-chart/values.yaml` as the sources of truth and mirror the final configuration in the corresponding root files.

- **Backend Dockerfiles:** CI builds with the root `Dockerfile` and uses the repository root as its build context. Docker Compose uses `src/backend/Dockerfile` with `src/backend/` as its build context. `COPY` resolves source paths relative to that context. The root Dockerfile therefore needs `COPY src/backend/ /app/`, while `COPY . /app` already selects the backend files in the Compose build. Both Dockerfiles serve a purpose.
- **Kubernetes Deployments:** The current GitHub Actions workflow still attempts to apply the standalone `deployment.yaml` directly. Argo CD renders its Deployment from `helm/app-chart/templates/deployment.yaml`. These are two deployment paths for the same backend. If the paths evolve independently, they can deploy different images or settings, making it harder to determine which configuration is running.

---

### Issue #1

- **File & Line(s):** `Dockerfile:14`
- **Category:** Reliability
- **Why it is a problem:** The root build expects `requirements.txt` and `main.py` in `/app`, but it copies them into `/app/src/backend`.
- **Production impact:** Dependency installation fails. Correcting only the install path would still leave Uvicorn unable to import `main`.
- **Proposed remediation:** Copy dependencies and application files explicitly from `src/backend/` and verify the build using the same context as CI.

---

### Issue #2

- **File & Line(s):** `Dockerfile:5–6`, `deployment.yaml:40–43`, `values.yaml:13–19`, `helm/app-chart/values.yaml:13–19`, `helm/app-chart/templates/deployment.yaml:39–40` (original line numbers)
- **Category:** Security
- **Why it is a problem:** Credentials are stored in plaintext and can appear in image metadata or rendered manifests. Helm also configures a database superuser.
- **Production impact:** Access to the source, image, or manifest can expose credentials. The superuser role increases the impact of a compromise.
- **Proposed remediation:** Rotate the credentials, inject them at runtime using `secretKeyRef`, and give the application a dedicated database role with only the permissions it needs. Apply the same Secret reference in `helm/app-chart/values.yaml` and update `helm/app-chart/templates/deployment.yaml` to read `DB_PASSWORD` through `secretKeyRef`.

---

### Issue #3

- **File & Line(s):** `Dockerfile:2,10,14–21`
- **Category:** Security
- **Why it is a problem:** The base image uses the mutable `latest` tag. The `RUN curl … | bash` instruction also downloads a telemetry installer from an external repository's `master` branch and immediately executes it as root in the build container. The Dockerfile pins no version of the script and verifies neither its signature nor its checksum.
- **Production impact:** Changes to the base image or installer can cause the same application commit to produce different images or fail to build. If the script source is compromised, the installer can modify files or install software that ships in the published image.
- **Proposed remediation:** Pin the base image by digest. Remove the installer because the challenge does not require the telemetry agent. If the agent becomes a requirement, use an approved release and verify its signature or check it against a trusted checksum before running it.

---

### Issue #4

- **File & Line(s):** `Dockerfile:13–25`
- **Category:** Security
- **Why it is a problem:** The original Dockerfile installs build tools and runs Uvicorn in the same image. Tools such as `gcc` and PostgreSQL development headers stay in the final image even though the application does not need them at runtime. The Dockerfile also leaves the container user set to root. Because it copies the source code before installing dependencies, changing `main.py` can invalidate the dependency layer even when `requirements.txt` stays the same.
- **Production impact:** Build tools increase the image size and the number of packages to maintain. Running the application as root gives a compromised process broader permissions inside the container. Reinstalling dependencies for source-only changes also slows down CI builds.
- **Proposed remediation:** Split the Dockerfile into `builder` and `runtime` stages. In `builder`, copy `src/backend/requirements.txt` first and install dependencies into `/opt/venv`. In `runtime`, copy the virtual environment and then the backend code, leaving the build tools in `builder`. Create `appuser` with UID and GID `10001` and set `USER appuser` so the application starts with that identity by default.
- **Verification:** The multi-stage image built successfully. Running `docker run --rm --entrypoint id order-backend:local` returned `uid=10001(appuser)` and `gid=10001(appuser)`, confirming the image's default runtime user.

---

### Issue #5

- **File & Line(s):** `Dockerfile:25`
- **Category:** Reliability
- **Why it is a problem:** The shell-form `ENTRYPOINT` runs the startup command through `/bin/sh -c`. When Docker sends a stop signal to the container's main process, the shell may fail to forward it to Uvicorn. The `--reload` flag also starts a file watcher for local development.
- **Production impact:** During a rollout or a restart, Docker may force-stop the container after the grace period expires. This can interrupt requests that Uvicorn would otherwise have time to finish. The reload watcher adds a process that the production container does not need.
- **Proposed remediation:** Use the JSON exec form of `ENTRYPOINT` to launch `python -m uvicorn` directly as PID 1. Keep the existing `main:app` module, host `0.0.0.0`, and port `8080`, and remove `--reload`.
- **Verification:** The image rebuilt without the `JSONArgsRecommended` warning. After `docker stop`, Uvicorn logged `Shutting down`, `Application shutdown complete`, and `Finished server process [1]`, confirming a graceful shutdown.

---

### Issue #6

- **File & Line(s):** `deployment.yaml:15` (selector), `deployment.yaml:20` (pod label changed), `helm/app-chart/templates/deployment.yaml:14` (selector), `helm/app-chart/templates/deployment.yaml:19` (pod label changed).
- **Category:** Kubernetes Best Practice
- **Why it is a problem:** A Deployment uses `spec.selector.matchLabels` to identify its pods. In both manifests, the selector requires `tier: api-backend`, but `spec.template.metadata.labels` originally assigned `tier: wrong-backend` to the pods.
- **Production impact:** The Kubernetes API rejects the Deployment because its selector does not match the labels on the pod template. The rollout cannot proceed with that manifest.
- **Proposed remediation:** Change the pod template label to `tier: api-backend` on line 20 of `deployment.yaml` and line 19 of the Helm template. Keep the existing selector because `spec.selector` is immutable after a Deployment is created.
- **Verification:** The standalone manifest has `tier: api-backend` on lines 15 and 20. The locally rendered Helm manifest shows the matching values on lines 16 and 21. No manifest was applied to a cluster during this check.

---

### Issue #7

- **File & Line(s):** `deployment.yaml:33` (container port), `deployment.yaml:51–52` (liveness), `deployment.yaml:56–61` (readiness added), `helm/app-chart/templates/deployment.yaml:32` (container port), `helm/app-chart/templates/deployment.yaml:48–49` (liveness), `helm/app-chart/templates/deployment.yaml:53–58` (readiness added), `values.yaml:25` and `helm/app-chart/values.yaml:25` (Service target port). Line numbers refer to the files after the Issue #7 edits.
- **Category:** Reliability
- **Why it is a problem:** Uvicorn listens on port `8080`, but both Deployment definitions originally declared `8000`, and the Helm Service forwarded requests to `8000`. The liveness probe also called `/wrong-healthcheck`, a route the backend does not expose. Without a readiness probe, Kubernetes had no check for whether the backend could connect to PostgreSQL before receiving traffic.
- **Production impact:** Service requests can fail because they reach the wrong port. A failing liveness probe can repeatedly restart an otherwise healthy API. Without readiness checks, the Service can route requests to a pod while its database connection is unavailable.
- **Proposed remediation:** Set `containerPort: 8080` in both Deployment definitions. Configure liveness to call `/healthz` on `8080` and add a readiness probe that calls `/ready` on `8080` every five seconds, with a five-second timeout. Set `targetPort: 8080` in both Helm values files so the Service continues to accept client traffic on port `80` and forwards it to port `8080` on the pod.
- **Verification:** Local Helm rendering confirmed the probe configuration and that the Service forwards port `80` to `8080` with either values file. In Docker, with local port `8081` mapped to container port `8080`, `/healthz` returned HTTP `200` and `/ready` returned HTTP `503` because PostgreSQL was unavailable. Kubernetes Service routing and probe behavior remain unverified in a cluster.

---

### Issue #8

- **File & Line(s):** `deployment.yaml:22–26` (pod security context) and `deployment.yaml:31–37` (container security context). `helm/app-chart/templates/deployment.yaml:21–25` (pod security context) and `helm/app-chart/templates/deployment.yaml:30–36` (container security context). The removed socket blocks were at `deployment.yaml:57–64` and `helm/app-chart/templates/deployment.yaml:52–59` in the original files.
- **Category:** Security
- **Why it is a problem:** Both manifests originally put `privileged`, `allowPrivilegeEscalation`, and `readOnlyRootFilesystem` under the pod security context, even though these fields belong to the container security context. Both also mounted the node's Docker socket through a `hostPath` volume. The backend only needs to serve HTTP and connect to PostgreSQL.
- **Production impact:** Strict Kubernetes validation can reject the misplaced fields and block the rollout. If the socket is available and accessible, a compromised backend could send requests to the node's Docker daemon and manage containers on that node. If the socket is absent, the mount can prevent the pod from starting.
- **Proposed remediation:** In both manifests, set `runAsNonRoot: true`, `runAsUser: 10001` (the UID of `appuser`), and seccomp `RuntimeDefault` at pod level. Set `privileged: false`, `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true`, and `capabilities.drop: [ALL]` at container level. Remove the `docker-sock` entry from both `volumeMounts` and `volumes`.
- **Verification:** Inspection of the standalone manifest and local Helm rendering confirmed both security contexts and the removal of the Docker socket mount. The local Docker smoke test returned HTTP `200` from `/healthz` with UID and GID `10001`, a read-only root filesystem, all capabilities dropped, and `no-new-privileges`. Kubernetes admission and runtime behavior remain unverified in a cluster.

---

### Issue #9

- **File & Line(s):** `values.yaml:23` and `helm/app-chart/values.yaml:23` (`service.type` changed). The separate Ingress finding applies to lines 27–41 in both files.
- **Category:** Security
- **Why it is a problem:** The chart originally configured the backend Service as `LoadBalancer`, which can provision a load balancer outside the cluster. Separately, the Ingress configuration uses `host: "*"`, which is invalid in this field, leaves TLS empty, and disables HTTPS redirection.
- **Production impact:** Depending on the platform, the load balancer can expose the backend directly. The invalid Ingress host can block deployment of that resource, and an external HTTP route without TLS can carry unencrypted traffic.
- **Proposed remediation:** For Task 2, change `service.type` from `LoadBalancer` to `ClusterIP` in both values files. The Service accepts traffic on port `80` and forwards it to port `8080` on the pod. If external access is required, configure a valid Ingress hostname, a TLS Secret, and HTTPS redirection as a separate change.
- **Verification:** Local Helm rendering with the chart defaults and with the root `values.yaml` confirmed `type: ClusterIP`, `port: 80`, and `targetPort: 8080`. The Ingress finding remains open.

---

### Issue #10

- **File & Line(s):** `pipeline.yaml:21–29` and `.github/workflows/pipeline.yaml:21–29` (Python setup and test steps after the edits). Added `tests/test_health.py`.
- **Category:** CI/CD
- **Why it is a problem:** The original test step ran `pytest tests/` before a test suite existed at that path. The workflow did not explicitly install the backend dependencies, and `continue-on-error: true` allowed later steps to run even when the test command failed.
- **Production impact:** The job could attempt to build and publish an image after a test failure, allowing a regression to reach the registry.
- **Proposed remediation:** Configure Python 3.12 in both pipeline files, install dependencies from `src/backend/requirements.txt`, and run `python -m pytest -q tests/` without `continue-on-error`. Add unit tests for the liveness response and for the readiness handler returning HTTP `503` when PostgreSQL is unavailable.
- **Verification:** Both unit tests passed locally. In a `bash -e` check, the simulated build step ran after the tests passed and was skipped when pytest failed because the specified test file did not exist. The full GitHub Actions workflow has yet to be verified.

---

### Bonus Issues (Optional)

#### Issue #11

- **File & Line(s):** `deployment.yaml:69–75` (`resources`), `values.yaml:43–49` and `helm/app-chart/values.yaml:43–49` (`resources`), `values.yaml:54–55` and `helm/app-chart/values.yaml:54–55` (HPA maximum and CPU target), `helm/app-chart/templates/deployment.yaml:8–10` (conditional `replicas`), and `helm/app-chart/templates/hpa.yaml:1–20` (new HPA template). Line numbers refer to the files after the Issue #11 edits. The separate `Recreate` finding is in `deployment.yaml:10–11` and `helm/app-chart/templates/deployment.yaml:11–12`.
- **Category:** Reliability
- **Why it is a problem:** The manifests originally set resource limits without explicit CPU and memory requests. When a limit is specified and no request is supplied or defaulted by admission, Kubernetes uses the limit as the request, which can reserve more capacity than the backend needs. The chart also set `autoscaling.enabled: true` without a template to create an HPA. Its original 1% CPU target was too low as a starting point for this application. Separately, with one replica and the `Recreate` strategy, the old pod is stopped before the replacement is ready.
- **Production impact:** Oversized effective requests can leave pods pending on smaller nodes. Without an HPA resource, the deployment cannot scale from the configured CPU policy. If the original policy were applied, ordinary CPU activity could trigger unnecessary scale-out. `Recreate` can interrupt traffic during a rollout.
- **Proposed remediation:** Set CPU and memory requests to `100m` and `128Mi`, and limits to `500m` and `256Mi`, in the standalone Deployment and both Helm values files. Requests guide pod scheduling and the CPU request provides the baseline for HPA utilization. The CPU limit caps CPU usage and the memory limit caps memory usage. These values are initial sizing estimates for the backend and should be validated under representative load.
- **HPA configuration:** Set the range to 1–3 replicas and the average CPU utilization target to 70% in both values files. With a `100m` CPU request, 70% corresponds to about `70m` CPU per pod on average. Add an `autoscaling/v2` HPA template that targets the Deployment by its Helm-generated name and renders only when autoscaling is enabled. Render `spec.replicas` only when autoscaling is disabled, so the fixed replica count does not override the HPA-managed count when Helm reapplies the manifest.
- **Verification:** Local Helm rendering with both sets of values confirmed an HPA targeting `order-backend-order-service`, with a minimum of 1 replica, a maximum of 3, and a 70% CPU target. The rendered Deployment omitted `spec.replicas` with autoscaling enabled and showed `replicas: 1` with it disabled. Actual scaling requires pod CPU metrics in a Kubernetes cluster. Resource sizing under load and the separate `Recreate` finding remain open.

---

#### Issue #12

- **File & Line(s):** `.github/workflows/pipeline.yaml` and `pipeline.yaml`, original lines `3–5` (triggers), `7` (permissions), `15` (checkout reference), and `17–19` (registry login). The replacement login step now follows `Run Test Suite` in both files.
- **Category:** CI/CD
- **Why it is a problem:** The original workflow ran on push and pull request events without branch filters. It gave the GitHub token `write-all` permissions, fetched `actions/checkout` from the moving `master` branch, and embedded a registry token directly in a `docker login` command. The login step also ran before the tests.
- **Production impact:** Events outside `main` could start the production workflow. Excessive GitHub token permissions increase the impact if a workflow step is compromised. A valid registry token exposed in the source or its history could be reused by anyone who obtains it.
- **Proposed remediation:** Trigger the workflow only on pushes to `main` and grant the GitHub token `contents: read` for checkout. Use `actions/checkout@v4` to track the released major version. Keep checkout before Python setup and testing. After the tests pass, use `docker/login-action@v4` with `REGISTRY_USERNAME` and `REGISTRY_TOKEN` from GitHub Actions Secrets. The configured host matches the existing image push destination. Revoke and replace the old token if it was real. Mirror the updated workflow in the root `pipeline.yaml`.
- **Verification:** `diff -q` confirmed that the two pipeline files were identical. Local `actionlint` reported only the separate commit-message interpolation finding tracked in Issue #13. Registry authentication and publishing have yet to be verified in GitHub Actions with valid secrets and a reachable registry.

---

#### Issue #13

- **File & Line(s):** `.github/workflows/pipeline.yaml:35–37` (the `Print Commit Info` step before removal, with the unsafe expression on line 37).
- **Category:** Security
- **Why it is a problem:** GitHub Actions substituted the commit message into the inline `run:` script before the shell parsed it. Shell quotes around the expression did not prevent characters in the commit message from becoming part of the script's syntax.
- **Production impact:** A crafted commit message could cause unintended commands to run with the CI job's access. Because the logging step ran after registry login, those commands could potentially use the authenticated Docker session or alter files before the image build.
- **Remediation:** Removed the entire `Print Commit Info` step. It only logged the commit message, and the build and publishing steps did not depend on it.
- **Verification:** `actionlint` initially flagged the expression on line 37. After the step was removed, rerunning `actionlint` on the active workflow produced no diagnostics.

---

#### Issue #14

- **File & Line(s):** `.github/workflows/pipeline.yaml` (original build and publish step at lines 31–34, now split into `Build Docker Image`, `Scan Docker Image`, and `Push Docker Image`). Root `Dockerfile` (the `libzstd1` upgrade in the `runtime` stage, immediately before `USER appuser`).
- **Category:** CI/CD
- **Why it is a problem:** The original pipeline published the mutable `latest` tag immediately after building. There was no vulnerability check between the build and the push, and the published tag did not identify the source commit.
- **Production impact:** An image with known vulnerabilities could reach the registry. Reusing the same tag made it harder to trace a deployment to the commit that produced it.
- **Workflow changes:** Split build and push into separate steps and tag the image with the full Git commit SHA. Insert `aquasecurity/trivy-action@v0.36.0` between them and scan the exact image that the push step references. Set the severity filter to `HIGH,CRITICAL` and the exit code to `1` so findings at either severity stop the job before publishing.
- **Image change:** Add a targeted APT upgrade for `libzstd1` in the Dockerfile's `runtime` stage. Refresh the APT indexes, upgrade only the installed `libzstd1` package, and remove the indexes. Rebuild the runtime stage without its cached layers and use `dpkg-query` to confirm that the installed version is `1.5.7+dfsg-1+deb13u1`. The Python base tag and application dependencies were kept as configured.
- **Verification (2 December 2026):** `actionlint` reported no diagnostics after the workflow edit. Local scans with Trivy 0.70.0 showed a reduction from 54 to 53 HIGH Debian findings. The three HIGH Starlette findings were unchanged, and both scans reported zero CRITICAL findings. `CVE-2026-124851` was absent from the rescan. The remaining 56 HIGH findings would block publishing under the configured policy. Registry publishing was not exercised.
- **Remaining review findings:** CI still uses `--no-cache` and attempts a direct Kubernetes apply with validation disabled. Those items were outside the build, scan, and push changes described here.

The table groups repeated findings by package family. Trivy did not list a fixed version for the remaining Debian findings in the rescan.

| Component | Vulnerability IDs | Result or fixed version reported by Trivy |
|---|---|---|
| Debian `libzstd1` | `CVE-2026-124851` | Resolved in the image with `1.5.7+dfsg-1+deb13u1`. |
| Debian `util-linux` | `CVE-2026-76642`, `CVE-2026-78408`, `CVE-2026-78409`, `CVE-2026-78410` | Open. |
| Debian `acl` | `CVE-2026-54369` | Open. |
| Debian `ncurses` | `CVE-2025-69720` | Open. |
| Debian `sqlite` | `CVE-2026-119373`, `CVE-2026-119374`, `CVE-2026-119379` | Open. |
| Debian `openssl` | `CVE-2026-107494`, `CVE-2026-124709` | Open. |
| Debian `systemd` | `CVE-2026-16742` | Open. |
| Debian `perl-Archive-Tar` | `CVE-2026-9538` | Open. |
| Python `starlette==0.36.3` | `CVE-2024-47874` | Fixed in `0.40.0`. |
| Python `starlette==0.36.3` | `CVE-2026-48818` | Fixed in `1.1.0`. |
| Python `starlette==0.36.3` | `CVE-2026-54283` | Fixed in `1.3.1`. |

Review the Starlette upgrades with the application team because FastAPI constrains the compatible version range.

---

#### Issue #15

- **File & Line(s):** `argocd/application.yaml:12` (`targetRevision`), `argocd/application.yaml:22` (`prune`), and `argocd/application.yaml:23` (`selfHeal`). Lines 26–27 contain the additional validation and dry-run findings.
- **Category:** GitOps
- **Why it is a problem:** Argo CD tracks `HEAD`, disables pruning and self-healing, and relaxes validation and dry-run checks.
- **Production impact:** Production can pick up changes outside an approved release. Removed resources can remain active, and manual drift can persist.
- **Proposed remediation:** Set `targetRevision` to a protected release tag, enable `prune` and `selfHeal`, and retain validation and dry-run checks.
- **Release revision:** This local submission leaves `targetRevision: HEAD` because the repository configured in Argo CD returned no tags. Referencing an unpublished tag would prevent Argo CD from resolving the Helm chart. For a live deployment, publish a stable release tag in the repository Argo CD watches and update `targetRevision` to that tag. The release tag requirement remains open. `prune` and `selfHeal` can be configured independently.
