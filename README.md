# ADK Chatbot on Google Cloud Run

Minimal general-purpose chat agent using Google ADK and Gemini Developer API. ADK's built-in web UI is for private development/testing only; do not expose it publicly. No database or bucket is necessary. Sessions may be lost when the container restarts.

## Local setup (Windows PowerShell)

1. Create a Gemini Developer API key at https://aistudio.google.com/apikey. Use a project with free-tier access and check the model's quota. Do not enable paid Gemini billing for this experiment.
2. From this folder, run:

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
Copy-Item chat_agent/.env.example chat_agent/.env
notepad chat_agent/.env
```

Replace YOUR_API_KEY in the local .env. Then run:

```powershell
.\.venv\Scripts\adk.exe web --port 8000
```

Open http://localhost:8000, select chat_agent and ask a question. Stop with Ctrl+C.

Optional Docker test (Docker Desktop running):

```powershell
docker build -t adk-chatbot .
docker run --rm -p 8080:8080 --env-file chat_agent/.env adk-chatbot
```

Open http://localhost:8080.

## GitHub

Create an empty repository named adk-chatbot. From this directory:

```bash
git init
git add .
git status
git diff --cached
# Confirm no real keys or credentials appear before committing.
git commit -m "Add minimal ADK chatbot"
git branch -M main
git remote add origin https://github.com/YOUR_USERNAME/adk-chatbot.git
git push -u origin main
```

## Google Cloud Shell deployment

Use your existing trial project. Open Cloud Shell in https://console.cloud.google.com. The following are Bash commands. Replace PROJECT_ID and YOUR_USERNAME with your own values. Your trial project must have billing linked; the Gemini Developer API key may belong to a separate free-tier project.

```bash
export PROJECT_ID="YOUR_PROJECT_ID"
export REGION="us-central1"
gcloud config set project "$PROJECT_ID"
gcloud services enable run.googleapis.com artifactregistry.googleapis.com secretmanager.googleapis.com iam.googleapis.com

git clone https://github.com/YOUR_USERNAME/adk-chatbot.git
cd adk-chatbot

gcloud artifacts repositories create adk-images --repository-format=docker --location="$REGION"
gcloud iam service-accounts create adk-chatbot
export SA="adk-chatbot@$PROJECT_ID.iam.gserviceaccount.com"
```

Create a secret called `gemini-api-key` in the GCP Secret Manager console (https://console.cloud.google.com/security/secret-manager), containing your Gemini API key. Use the same infrastructure project. Then grant the runtime identity access:

```bash
gcloud secrets add-iam-policy-binding gemini-api-key --member="serviceAccount:$SA" --role=roles/secretmanager.secretAccessor

gcloud auth configure-docker "$REGION-docker.pkg.dev"
export IMAGE="$REGION-docker.pkg.dev/$PROJECT_ID/adk-images/chatbot:v1"
docker build -t "$IMAGE" .
docker push "$IMAGE"

gcloud run deploy adk-chatbot \
  --image "$IMAGE" --region "$REGION" \
  --service-account "$SA" \
  --port 8080 --cpu 1 --memory 1Gi \
  --min-instances 0 --max-instances 1 --cpu-throttling \
  --no-allow-unauthenticated \
  --set-env-vars GOOGLE_GENAI_USE_VERTEXAI=FALSE,GOOGLE_GENAI_USE_ENTERPRISE=FALSE,GEMINI_MODEL=gemini-3.5-flash-lite \
  --set-secrets GOOGLE_API_KEY=gemini-api-key:latest
```

If a resource already exists, reuse it rather than creating it again. Your deploying identity needs permission to use the runtime service account and deploy Cloud Run. If required, grant your own Google identity Cloud Run Invoker on this service only.

## Access the deployed private app

In an authenticated local terminal with gcloud installed, or in Cloud Shell:

```bash
gcloud run services proxy adk-chatbot --region us-central1 --project YOUR_PROJECT_ID --port 8080
```

Open http://localhost:8080 locally, or use Cloud Shell Web Preview on port 8080. The local proxy forwards to the remote service; the model and ADK run through the cloud deployment. Stop the proxy with Ctrl+C. Do not use the development UI for public production hosting.

## Update the app

Edit chat_agent/agent.py, commit and push to GitHub. In Cloud Shell, run git pull, rebuild and push using a new image tag (e.g. v2), then deploy that image with `gcloud run services update adk-chatbot --region us-central1 --image "$IMAGE"` after setting IMAGE to the new tag. Git pushes alone do not redeploy the app.

## Costs and cleanup

ADK is free, Gemini free-tier access is model/project-specific, and Cloud Run and Artifact Registry are usage-metered. The trial covers eligible infrastructure charges; it is not a universal Gemini credit. Monitor billing, use min instances 0, keep the service private and clean up old images. Budget alerts are not hard caps.

To stop the experiment, delete the Cloud Run service, unneeded Artifact Registry repository and secret from the console. Delete only resources dedicated to this demo. The code remains in GitHub.

Reference: https://docs.cloud.google.com/run/docs/ai/build-and-deploy-ai-agents/deploy-adk-agent ; https://ai.google.dev/gemini-api/docs/pricing

The code is a minimal starter; dependencies are not pinned. Syntax checked, but not live-tested against a Gemini key or GCP account.
