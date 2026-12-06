#!/usr/bin/env bash
# ==============================================================================
# GitLab CI calling example (e.g. from the app repository 'api'):
#
# stages:
#   - release
#
# promote_to_dev:
#   stage: release
#   image: alpine:latest
#   before_script:
#     - apk add --no-cache git bash
#     - git config --global user.email "ci-bot@company.com"
#     - git config --global user.name "CI Bot"
#   script:
#     - git clone https://oauth2:${GITOPS_PUSH_TOKEN}@gitlab.com/org/platform-gitops.git
#     - cd platform-gitops
#     - ./scripts/update-image-tag.sh "product-a" "api" "generic-app" "dev" "$CI_COMMIT_SHORT_SHA"
#   only:
#     - main
# ==============================================================================

set -euo pipefail

# Argument check
if [ "$#" -ne 5 ]; then
  echo "Error: Wrong number of arguments." >&2
  echo "Usage: $0 <team> <app> <chart> <env> <sha>" >&2
  exit 1
fi

TEAM="$1"
APP="$2"
CHART="$3"
ENV="$4"
SHA="$5"

# Compute values file path
TARGET_FILE="environments/${TEAM}/${CHART}/${APP}/${ENV}/values.yaml"

echo "Updating image tag for ${APP} in environment ${ENV}..."
echo "Target file: ${TARGET_FILE}"

# Check if target values file exists
if [ ! -f "$TARGET_FILE" ]; then
  echo "Error: Target configuration file '${TARGET_FILE}' does not exist." >&2
  echo "This may happen if the application is not configured for environment '${ENV}' (e.g., asymmetric deployments like train-job)." >&2
  exit 1
fi

# Update tag in-place preserving formatting and comments
# Indentation friendly regex: matches key 'tag:' (quoted or unquoted values)
sed -i -E 's/([[:space:]]*tag:[[:space:]]*)"?[^"[[:space:]]]+"?/\1"'"$SHA"'"/' "$TARGET_FILE"

echo "Successfully updated tag to '${SHA}' in ${TARGET_FILE}."

# Git commit and push (skip if DRY_RUN is set to true)
if [ "${DRY_RUN:-false}" = "true" ]; then
  echo "[DRY RUN] Skipping git commit and push."
  echo "Local diff:"
  git diff "$TARGET_FILE"
else
  git add "$TARGET_FILE"
  # Check if anything changed
  if git diff --cached --quiet; then
    echo "No changes detected. File is already up-to-date."
  else
    git commit -m "chore(${TEAM}/${APP}): update image tag to ${SHA} in ${ENV}"
    
    # Push with pull-rebase retry loop to handle concurrent updates cleanly
    MAX_RETRIES=5
    for attempt in $(seq 1 $MAX_RETRIES); do
      echo "Attempting to push changes (attempt $attempt/$MAX_RETRIES)..."
      # Try pulling with rebase to ensure we have the latest commits
      git pull --rebase origin main || true
      if git push origin main; then
        echo "Push succeeded!"
        break
      fi
      if [ "$attempt" -eq "$MAX_RETRIES" ]; then
        echo "Error: Git push failed after $MAX_RETRIES attempts." >&2
        exit 1
      fi
      sleep $((attempt * 2))
    done
  fi
fi
