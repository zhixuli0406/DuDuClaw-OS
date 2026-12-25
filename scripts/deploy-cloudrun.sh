#!/usr/bin/env bash
# Build the public site (website/ + docs) and deploy it to Cloud Run.
#
#   GCP_PROJECT_ID=<project> DEPLOYER_SA=<sa@project.iam.gserviceaccount.com> \
#     scripts/deploy-cloudrun.sh            # build + deploy
#   SKIP_BUILD=1 GCP_PROJECT_ID=<project> DEPLOYER_SA=<sa> \
#     scripts/deploy-cloudrun.sh            # reuse an existing _site/
#
# Deploys run as an explicit deployer service account (never an interactive
# login). Domain mapping is a one-time step documented in website/README.md,
# not part of this script.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SERVICE="${SERVICE:-duduclaw-os-site}"
PROJECT="${GCP_PROJECT_ID:-}"
REGION="${REGION:-asia-east1}"
ACCOUNT="${DEPLOYER_SA:-}"
SITE_URL="${SITE_URL:-https://os.duduclaw.dudustudio.monster}"
export SITE_URL DOCS_BASE="${DOCS_BASE:-/docs}"

if [[ "${LANDING_ONLY:-0}" == "1" ]]; then
  echo "deploy: refusing LANDING_ONLY=1 deployment; full site + /docs/ build is required" >&2
  exit 1
fi

if [[ "${ALLOW_UNPINNED_PLATFORM_DOCS:-0}" == "1" ]]; then
  echo "deploy: refusing ALLOW_UNPINNED_PLATFORM_DOCS=1 deployment; approved v1.89.0 platform docs commit is required" >&2
  exit 1
fi

if [[ -z "$PROJECT" || -z "$ACCOUNT" ]]; then
  echo "Error: GCP_PROJECT_ID and DEPLOYER_SA environment variables are required." >&2
  echo "Usage: GCP_PROJECT_ID=my-gcp-project DEPLOYER_SA=deployer@my-gcp-project.iam.gserviceaccount.com $0" >&2
  exit 1
fi

# Reject unreplaced template placeholders and enforce standard GCP / email formats.
project_lc="$(printf '%s' "$PROJECT" | tr '[:upper:]' '[:lower:]')"
account_lc="$(printf '%s' "$ACCOUNT" | tr '[:upper:]' '[:lower:]')"
if [[ "$PROJECT" == *"<"* || "$PROJECT" == *">"* || \
      "$project_lc" =~ ^(your[-_]?project|my[-_]?gcp[-_]?project|change[-_]?me|replace[-_]?me|placeholder|example) ]]; then
  echo "Error: GCP_PROJECT_ID appears to be an unreplaced placeholder value." >&2
  exit 1
fi
if [[ ! "$PROJECT" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]]; then
  echo "Error: GCP_PROJECT_ID must be a valid GCP project ID (6-30 lowercase letters, digits, or hyphens)." >&2
  exit 1
fi
if [[ "$ACCOUNT" == *"<"* || "$ACCOUNT" == *">"* || \
      "$account_lc" =~ ^(your[-_]?|change[-_]?me|replace[-_]?me|placeholder) || \
      "$account_lc" =~ @(example\.(com|org|net)|your[-_]?project\.|my[-_]?gcp[-_]?project\.) ]]; then
  echo "Error: DEPLOYER_SA appears to be an unreplaced placeholder value." >&2
  exit 1
fi
if [[ ! "$ACCOUNT" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]@[a-z][a-z0-9-]{4,28}[a-z0-9]\.iam\.gserviceaccount\.com$ ]]; then
  echo "Error: DEPLOYER_SA must be a GCP service account email (<sa-id>@<project-id>.iam.gserviceaccount.com)." >&2
  exit 1
fi

if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
  "$ROOT/scripts/build-site.sh"
fi

# Fail closed before staging if _site/ is missing docs, 404, search indexes,
# analytics scripts, or contains executable inline scripts / stale partial output.
"$ROOT/scripts/verify-site-bundle.sh" "$ROOT/_site"

STAGE="$ROOT/deploy/cloudrun/_site"
rm -rf "$STAGE"
cp -R "$ROOT/_site" "$STAGE"
echo "staged $(find "$STAGE" -type f | wc -l | tr -d ' ') files"

gcloud --account="$ACCOUNT" --project="$PROJECT" run deploy "$SERVICE" \
  --source "$ROOT/deploy/cloudrun" \
  --region "$REGION" \
  --platform managed \
  --allow-unauthenticated \
  --port 80 \
  --cpu 1 --memory 256Mi \
  --min-instances 0 --max-instances 3 \
  --quiet

# A staged rollout (deploy --no-traffic --tag, then update-traffic
# --to-revisions) leaves traffic pinned to that revision, and every later
# deploy then creates a revision that never serves (2026-10-11 to 10-14).
# Route traffic to the latest revision and fail unless the new one serves it all.
gcloud --account="$ACCOUNT" --project="$PROJECT" run services update-traffic "$SERVICE" \
  --region "$REGION" --to-latest --quiet >/dev/null
gcloud --account="$ACCOUNT" --project="$PROJECT" run services describe "$SERVICE" \
  --region "$REGION" --format=json | python3 -c '
import json, sys
s = json.load(sys.stdin)["status"]
latest = s.get("latestReadyRevisionName")
serving = [t.get("revisionName") for t in s.get("traffic", []) if t.get("percent")]
if latest != s.get("latestCreatedRevisionName") or serving != [latest]:
    sys.exit(f"deploy: new revision is not serving all traffic (latest={latest}, serving={serving})")
print(f"serving {latest}")'

gcloud --account="$ACCOUNT" --project="$PROJECT" run services describe "$SERVICE" \
  --region "$REGION" --format="value(status.url)"
