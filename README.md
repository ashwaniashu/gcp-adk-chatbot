# ADK chatbot on GKE Autopilot

A Google Agent Development Kit (ADK) chatbot served by ADK's built-in web UI. The application runs in the existing GKE Autopilot cluster. Google Cloud external Application Load Balancing provides HTTPS; Google Identity-Aware Proxy (IAP) protects the application.

**Application:** [https://ashwani-ai.duckdns.org](https://ashwani-ai.duckdns.org)

The ADK web UI is a development-oriented interface. Keep it behind IAP and do not expose the Service directly to the internet.

## Architecture

```mermaid
flowchart LR
    U[Authorized user] -->|HTTPS :443| I[External GKE Ingress]
    I -->|IAP authorization| B[BackendConfig]
    B --> S[NEG-backed Service :80]
    S --> D[adk-chatbot Deployment :8080]
    D -->|Google API key from Kubernetes Secret| G[Gemini Developer API]
    GH[GitHub Actions on main] -->|GitHub OIDC / WIF| W[github-actions-deployer]
    W -->|push image| A[Artifact Registry]
    W -->|namespace-scoped RBAC| D
    W -->|namespace-scoped RBAC| C[ConfigMap]
```

## Repository structure

```text
.
├── .github/workflows/deploy.yml  # CI, image publish, and application rollout
├── chat_agent/
│   ├── agent.py                  # ADK root agent
│   └── .env.example              # Local-only environment template
├── gke/
│   ├── dev.yml                   # Application ConfigMap and Deployment
│   ├── ingress.yml               # Service, IAP BackendConfig, certificate, Ingress
│   └── rbac.yml                  # Namespace-scoped GitHub deployer permissions
├── scripts/setup-github-wif.sh   # Idempotent WIF and IAM bootstrap
├── Dockerfile
└── requirements.txt              # Pinned Python dependency set
```

## Local development

Requirements: Python 3.12 and a Gemini Developer API key.

In PowerShell from the repository root:

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
Copy-Item chat_agent\.env.example chat_agent\.env
notepad chat_agent\.env
```

Put a valid `GOOGLE_API_KEY` in the local ignored `.env`; do not commit it. Start the development UI:

```powershell
.\.venv\Scripts\adk.exe web --host 127.0.0.1 --port 8000 --allow_origins http://localhost:8000
```

Open `http://localhost:8000`, select `chat_agent`, and stop the process with Ctrl+C. For a container smoke test with Docker Desktop:

```powershell
docker build -t adk-chatbot:local .
docker run --rm -p 8080:8080 --env-file chat_agent\.env `
  -e ADK_ALLOWED_ORIGINS=http://localhost:8080 adk-chatbot:local
```

## Existing GCP infrastructure

The deployment targets the existing resources; this repository does not create or delete cloud infrastructure:

| Resource | Value |
|---|---|
| Project / number | `project-1ed3893d-543a-48ad-ae3` / `1021573664728` |
| Region / cluster | `us-central1` / `ai-platform-cluster` |
| Namespace | `ai-dev` |
| Artifact Registry | `us-central1-docker.pkg.dev/project-1ed3893d-543a-48ad-ae3/ai-docker-repo/adk-chatbot:<commit-sha>` |
| Deployment / Service | `adk-chatbot` / `adk-chatbot-service` |
| ConfigMap / application Secret | `adk-chatbot-config` / `adk-chatbot-secret` |
| IAP OAuth Secret / BackendConfig | `adk-iap-oauth` / `adk-chatbot-backend` |
| Ingress / certificate / static IP name | `adk-chatbot-ingress` / `adk-chatbot-cert` / `adk-chatbot-ip` |
| Public address | `34.149.128.201` |
| Application | `https://ashwani-ai.duckdns.org` |

`gke/dev.yml` has the application resources that CI applies. `gke/ingress.yml` describes the associated Service, IAP BackendConfig, managed certificate, and Ingress. The workflow never applies `gke/ingress.yml` or `gke/rbac.yml`, so routine releases cannot replace IAP, the HTTPS certificate, load-balancer settings, or deployment RBAC.

**Important:** `gke/ingress.yml` was not present in the checked-out repository. Its contents are a baseline assembled from the resource names and settings provided for this task, not a read-back of live GKE configuration. Compare its health-check and service settings with the live objects before manually applying it. Do not apply it merely to deploy an application release.

## Workload Identity Federation and GitHub setup

The workflow uses short-lived GitHub OIDC credentials and service-account impersonation; it does not use a service-account JSON key. Run the setup from a trusted Cloud Shell session authenticated as an administrator allowed to enable APIs and grant the specific IAM roles below. It enables APIs, creates the planned service account/pool/provider when missing, and grants only:

- `roles/artifactregistry.writer` on the existing `ai-docker-repo` repository.
- `roles/container.clusterViewer` on the project, to retrieve cluster connection details.
- `roles/iam.workloadIdentityUser` on the deployer service account to the repository's immutable GitHub repository ID.

The provider condition requires both the immutable repository and owner IDs and `refs/heads/main`. The script reads those IDs from GitHub repository metadata, using authenticated `gh api` if available (required for a private repository) and otherwise the public GitHub API; it never reads or prints application credentials.

For initial setup, publish these files on a non-`main` bootstrap branch first. The workflow does not run on that branch. Configure WIF, the GitHub variables, and Kubernetes RBAC before merging the branch into `main`, which triggers the first deployment.

```bash
git clone --branch ci-cd-bootstrap https://github.com/ashwaniashu/gcp-adk-chatbot.git
cd gcp-adk-chatbot
export PROJECT_ID="project-1ed3893d-543a-48ad-ae3"
export PROJECT_NUMBER="1021573664728"
export REGION="us-central1"
# For a private GitHub repository, authenticate the GitHub CLI first: gh auth login
bash scripts/setup-github-wif.sh
```

Copy the two values printed at the end into **GitHub → Settings → Secrets and variables → Actions → Variables** for `ashwaniashu/gcp-adk-chatbot`:

| Repository variable | Value |
|---|---|
| `WIF_PROVIDER` | `projects/1021573664728/locations/global/workloadIdentityPools/github-pool/providers/github-provider` |
| `WIF_SERVICE_ACCOUNT` | `github-actions-deployer@project-1ed3893d-543a-48ad-ae3.iam.gserviceaccount.com` |

These are identifiers, not secrets. Do not add a service-account key to GitHub secrets.

## Kubernetes RBAC and application secrets

Using an administrator identity with access to the existing cluster, apply only the deployment Role and RoleBinding:

```bash
gcloud config set project project-1ed3893d-543a-48ad-ae3
gcloud container clusters get-credentials ai-platform-cluster --region us-central1
kubectl apply -f gke/rbac.yml
```

The deployer can get/create/patch ConfigMaps and Deployments and watch Deployments in `ai-dev`; it has no direct Kubernetes Secret permission. Treat this as highly privileged within that namespace: someone who can change the Deployment can create a pod that mounts or exports any namespace Secret, including `adk-chatbot-secret` or `adk-iap-oauth`. Limit GitHub write access, protect `main`, review workflow changes, and scope the namespace's other Secret exposure accordingly.

The running application reads `GOOGLE_API_KEY` from key `GOOGLE_API_KEY` in the existing `adk-chatbot-secret`. Create or rotate it only through an approved secret-management path; do not put values in this repository, workflow variables, or manifests. For example, from a protected file path in Cloud Shell, if the Secret does not already exist:

```bash
kubectl create secret generic adk-chatbot-secret \
  --namespace ai-dev \
  --from-file=GOOGLE_API_KEY=/secure/path/google-api-key.txt
```

The existing IAP OAuth Secret `adk-iap-oauth` is consumed by the GKE BackendConfig and is not accessed by CI. Do not recreate either existing Secret without first confirming its current keys and consumers. Avoid `kubectl get secret -o yaml` and never print decoded secret values.

## CI/CD behavior

`.github/workflows/deploy.yml` runs for pushes to `main` and manual dispatch. It:

1. Compiles the Python agent and parses the Kubernetes YAML.
2. Authenticates with the GitHub OIDC token through the restricted WIF provider.
3. Builds and pushes the image tagged with the full Git commit SHA.
4. Gets GKE credentials and applies only the two documents in `gke/dev.yml` (ConfigMap and Deployment), substituting the image tag.
5. Waits up to five minutes for the Deployment rollout and fails on an unsuccessful rollout.
6. Writes the image, commit, cluster, namespace, and URL to the GitHub Actions run summary.

Actions are pinned to verified release commit SHAs. A workflow concurrency group prevents simultaneous deployments. The Service, Ingress, BackendConfig, IAP, OAuth Secret, static IP, and managed certificate are not applied by this workflow.

## GKE control-plane connectivity requirement

GitHub-hosted `ubuntu-latest` runners need a network route to the cluster control-plane endpoint. This works only if the cluster has an accessible endpoint and its authorized-network/firewall settings permit the runner. A private endpoint reachable only inside the VPC will not work from a standard GitHub-hosted runner. For a private control plane, use a secured self-hosted runner with VPC connectivity or a deliberately configured GKE Connect Gateway path; do not broadly open the control plane or allowlist unstable GitHub-hosted IP ranges without an approved design.

## Manual application deployment

The GitHub workflow is the normal deployment path. To deploy manually, build and push a commit-tagged image using an authorized identity, then substitute its full Artifact Registry URI into `gke/dev.yml` and apply that file:

```bash
IMAGE="us-central1-docker.pkg.dev/project-1ed3893d-543a-48ad-ae3/ai-docker-repo/adk-chatbot:<commit-sha>"
sed "s|__IMAGE__|${IMAGE}|g" gke/dev.yml | kubectl apply -f -
kubectl rollout status deployment/adk-chatbot -n ai-dev --timeout=5m
```

This command intentionally excludes `gke/ingress.yml`.

## Troubleshooting and rollback

- **WIF permission denied:** Confirm the two repository variables, the exact GitHub repository/owner, a `main` ref, and that setup completed in the intended GCP project.
- **Artifact Registry denied:** Confirm the repo-level Artifact Registry Writer binding and that the image path uses `us-central1`, `ai-docker-repo`, and `adk-chatbot`.
- **GKE credentials succeed but `kubectl` is forbidden:** Apply `gke/rbac.yml` as a cluster administrator; check that the namespace and service-account subject are correct.
- **Cannot reach the control plane:** Check whether the endpoint is private or restricted by authorized networks. Use the connectivity options above rather than widening access casually.
- **Pod fails readiness or image pull:** Inspect `kubectl describe deployment adk-chatbot -n ai-dev` and pod events/logs. Confirm `adk-chatbot-secret` contains the expected key, and confirm the image tag exists. Do not include secret output in issue logs.
- **Roll back:** `kubectl rollout undo deployment/adk-chatbot -n ai-dev` and then `kubectl rollout status deployment/adk-chatbot -n ai-dev --timeout=5m`. To restore a specific known-good image, set the Deployment image to its prior commit-SHA URI and wait for rollout. A rollback does not revert ConfigMap contents.

## Cost considerations

GKE Autopilot, external load balancing, Artifact Registry storage, network egress, and Gemini API usage can incur charges. The existing managed certificate and static IP are part of the current deployment. Keep only needed image versions, monitor GCP billing and Gemini quota, and use budget alerts; alerts are not spending caps. Do not create additional clusters, load balancers, or paid services for this pipeline.
