#!/usr/bin/env bash
# Deploys or updates both Serverless Functions replicas of the guestbook API.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BACKEND="$ROOT/backend"
BUILD="$ROOT/build"

FUNCTION_A="${FUNCTION_A:-guestbook-api-a}"
FUNCTION_B="${FUNCTION_B:-guestbook-api-b}"
VERSION_A="${BACKEND_VERSION_A:-1.0.0}"
VERSION_B="${BACKEND_VERSION_B:-1.0.1}"
DATABASE_NAME="${YDB_DATABASE_NAME:-guestbook-db}"
SERVICE_ACCOUNT_NAME="${SERVICE_ACCOUNT_NAME:-guestbook-sa}"
RUNTIME="${FUNCTION_RUNTIME:-python312}"

if command -v python3 >/dev/null 2>&1; then
  PYTHON_BIN="${PYTHON:-python3}"
else
  PYTHON_BIN="${PYTHON:-python}"
fi

mkdir -p "$BUILD"

DB_JSON="$(yc ydb database get "$DATABASE_NAME" --format json)"
FULL_ENDPOINT="$(printf '%s' "$DB_JSON" | sed -n 's/.*"endpoint": "\([^"]*\)".*/\1/p')"
if [[ -z "$FULL_ENDPOINT" || "$FULL_ENDPOINT" != *"/?database="* ]]; then
  echo "Unexpected YDB endpoint format: $FULL_ENDPOINT" >&2
  exit 1
fi
YDB_ENDPOINT="${FULL_ENDPOINT%%/\?database=*}"
YDB_DATABASE="${FULL_ENDPOINT#*/\?database=}"

SA_ID="$(yc iam service-account get --name "$SERVICE_ACCOUNT_NAME" --format json | sed -n 's/.*"id": "\([^"]*\)".*/\1/p' | head -n 1)"
if [[ -z "$SA_ID" ]]; then
  echo "Service account '$SERVICE_ACCOUNT_NAME' not found" >&2
  exit 1
fi

ZIP_PATH="$BUILD/guestbook-function.zip"
rm -f "$ZIP_PATH"
(cd "$BACKEND" && "$PYTHON_BIN" -m zipfile -c "$ZIP_PATH" app.py requirements.txt)

FUNCTIONS_JSON="$(yc serverless function list --format json)"

deploy_replica() {
  local name="$1"
  local replica="$2"
  local version="$3"

  if ! printf '%s' "$FUNCTIONS_JSON" | grep -q "\"name\": \"$name\""; then
    yc serverless function create --name "$name" --description "Guestbook backend $replica" >/dev/null
    echo "Created function $name"
  fi

  local environment="YDB_ENDPOINT=$YDB_ENDPOINT,YDB_DATABASE=$YDB_DATABASE,REPLICA_ID=$replica,BACKEND_VERSION=$version"
  yc serverless function version create \
    --function-name "$name" \
    --runtime "$RUNTIME" \
    --entrypoint app.handler \
    --memory 256m \
    --execution-timeout 15s \
    --source-path "$ZIP_PATH" \
    --service-account-id "$SA_ID" \
    --environment "$environment" >/dev/null
  echo "Updated $name: $replica v$version"
}

deploy_replica "$FUNCTION_A" "replica-a" "$VERSION_A"
deploy_replica "$FUNCTION_B" "replica-b" "$VERSION_B"
echo "Functions are up to date."
