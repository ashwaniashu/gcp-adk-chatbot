#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT_ID="${PROJECT_ID:-project-1ed3893d-543a-48ad-ae3}"
PROJECT_NUMBER="${PROJECT_NUMBER:-}"
REGION="${REGION:-us-central1}"
REPOSITORY="${GITHUB_REPOSITORY:-ashwaniashu/gcp-adk-chatbot}"
POOL_ID="github-pool"
PROVIDER_ID="github-provider"
SERVICE_ACCOUNT_ID="github-actions-deployer"
ARTIFACT_REPOSITORY="ai-docker-repo"
CLUSTER_NAME="ai-platform-cluster"

for command_name in gcloud curl jq; do
  if ! command -v "${command_name}" >/dev/null 2>&1; then
    printf 'Required command is missing: %s\n' "${command_name}" >&2
    exit 1
  fi
done

if [[ ! "${PROJECT_ID}" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]]; then
  printf 'Invalid GCP project ID: %s\n' "${PROJECT_ID}" >&2
  exit 1
fi

if [[ "${REPOSITORY}" != "ashwaniashu/gcp-adk-chatbot" ]]; then
  printf 'This script is restricted to ashwaniashu/gcp-adk-chatbot; received %s\n' "${REPOSITORY}" >&2
  exit 1
fi

ACTUAL_PROJECT_NUMBER="$(gcloud projects describe "${PROJECT_ID}" \
  --format='value(projectNumber)')"

if [[ ! "${ACTUAL_PROJECT_NUMBER}" =~ ^[0-9]+$ ]]; then
  printf 'Could not determine a valid GCP project number for %s\n' "${PROJECT_ID}" >&2
  exit 1
fi

if [[ -n "${PROJECT_NUMBER}" && "${PROJECT_NUMBER}" != "${ACTUAL_PROJECT_NUMBER}" ]]; then
  printf 'Project number does not match project ID %s\n' "${PROJECT_ID}" >&2
  exit 1
fi

PROJECT_NUMBER="${ACTUAL_PROJECT_NUMBER}"

API_URL="https://api.github.com/repos/${REPOSITORY}"
if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
  GITHUB_METADATA="$(gh api "repos/${REPOSITORY}")"
else
  GITHUB_METADATA="$(curl --fail --silent --show-error --location \
    --header 'Accept: application/vnd.github+json' \
    --header 'X-GitHub-Api-Version: 2022-11-28' \
    "${API_URL}")"
fi
GITHUB_REPO_ID="$(jq --exit-status --raw-output '.id | select(type == "number")' <<<"${GITHUB_METADATA}")"
GITHUB_OWNER_ID="$(jq --exit-status --raw-output '.owner.id | select(type == "number")' <<<"${GITHUB_METADATA}")"
GITHUB_FULL_NAME="$(jq --exit-status --raw-output '.full_name' <<<"${GITHUB_METADATA}")"

if [[ "${GITHUB_FULL_NAME,,}" != "${REPOSITORY,,}" ]]; then
  printf 'GitHub API returned an unexpected repository identity: %s\n' "${GITHUB_FULL_NAME}" >&2
  exit 1
fi

SERVICE_ACCOUNT="${SERVICE_ACCOUNT_ID}@${PROJECT_ID}.iam.gserviceaccount.com"
POOL_RESOURCE="projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/${POOL_ID}"
PROVIDER_RESOURCE="${POOL_RESOURCE}/providers/${PROVIDER_ID}"
REPOSITORY_PRINCIPAL="principalSet://iam.googleapis.com/${POOL_RESOURCE}/attribute.repository_id/${GITHUB_REPO_ID}"
ATTRIBUTE_MAPPING="google.subject=assertion.sub,attribute.repository=assertion.repository,attribute.repository_id=assertion.repository_id,attribute.repository_owner_id=assertion.repository_owner_id,attribute.ref=assertion.ref"
ATTRIBUTE_CONDITION="assertion.repository_id == '${GITHUB_REPO_ID}' && assertion.repository_owner_id == '${GITHUB_OWNER_ID}' && assertion.ref == 'refs/heads/main'"

gcloud services enable \
  artifactregistry.googleapis.com \
  cloudresourcemanager.googleapis.com \
  container.googleapis.com \
  iam.googleapis.com \
  iamcredentials.googleapis.com \
  serviceusage.googleapis.com \
  sts.googleapis.com \
  --project="${PROJECT_ID}"

gcloud artifacts repositories describe "${ARTIFACT_REPOSITORY}" \
  --location="${REGION}" \
  --project="${PROJECT_ID}" >/dev/null
gcloud container clusters describe "${CLUSTER_NAME}" \
  --region="${REGION}" \
  --project="${PROJECT_ID}" >/dev/null

if ! gcloud iam service-accounts describe "${SERVICE_ACCOUNT}" \
  --project="${PROJECT_ID}" >/dev/null 2>&1; then
  gcloud iam service-accounts create "${SERVICE_ACCOUNT_ID}" \
    --display-name="GitHub Actions GKE deployer" \
    --project="${PROJECT_ID}"
fi

if ! gcloud iam workload-identity-pools describe "${POOL_ID}" \
  --location=global --project="${PROJECT_ID}" >/dev/null 2>&1; then
  gcloud iam workload-identity-pools create "${POOL_ID}" \
    --location=global \
    --display-name="GitHub Actions" \
    --description="OIDC identities for the approved GitHub repository" \
    --project="${PROJECT_ID}"
fi

if gcloud iam workload-identity-pools providers describe "${PROVIDER_ID}" \
  --workload-identity-pool="${POOL_ID}" \
  --location=global --project="${PROJECT_ID}" >/dev/null 2>&1; then
  gcloud iam workload-identity-pools providers update-oidc "${PROVIDER_ID}" \
    --workload-identity-pool="${POOL_ID}" \
    --location=global \
    --issuer-uri="https://token.actions.githubusercontent.com" \
    --attribute-mapping="${ATTRIBUTE_MAPPING}" \
    --attribute-condition="${ATTRIBUTE_CONDITION}" \
    --project="${PROJECT_ID}"
else
  gcloud iam workload-identity-pools providers create-oidc "${PROVIDER_ID}" \
    --workload-identity-pool="${POOL_ID}" \
    --location=global \
    --issuer-uri="https://token.actions.githubusercontent.com" \
    --attribute-mapping="${ATTRIBUTE_MAPPING}" \
    --attribute-condition="${ATTRIBUTE_CONDITION}" \
    --display-name="GitHub main branch" \
    --project="${PROJECT_ID}"
fi

gcloud iam service-accounts add-iam-policy-binding "${SERVICE_ACCOUNT}" \
  --role="roles/iam.workloadIdentityUser" \
  --member="${REPOSITORY_PRINCIPAL}" \
  --project="${PROJECT_ID}"

gcloud artifacts repositories add-iam-policy-binding "${ARTIFACT_REPOSITORY}" \
  --location="${REGION}" \
  --member="serviceAccount:${SERVICE_ACCOUNT}" \
  --role="roles/artifactregistry.writer" \
  --project="${PROJECT_ID}"

gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
  --member="serviceAccount:${SERVICE_ACCOUNT}" \
  --role="roles/container.clusterViewer" \
  --condition=None

printf '\nConfigure these GitHub repository Actions variables (not secrets):\n'
printf 'WIF_PROVIDER=%s\n' "${PROVIDER_RESOURCE}"
printf 'WIF_SERVICE_ACCOUNT=%s\n' "${SERVICE_ACCOUNT}"
printf '\nThe service account has Artifact Registry writer and GKE cluster viewer only.\n'
