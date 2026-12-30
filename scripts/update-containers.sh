#!/usr/bin/env bash
# Builds the backend image and deploys both Serverless Containers replicas.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BACKEND="$ROOT/backend"

REGISTRY_NAME="${REGISTRY_NAME:-guestbook-registry}"
CONTAINER_A="${CONTAINER_A:-guestbook-api-a}"
CONTAINER_B="${CONTAINER_B:-guestbook-api-b}"
VERSION_A="${BACKEND_VERSION_A:-1.0.0}"
VERSION_B="${BACKEND_VERSION_B:-1.0.1}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
DATABASE_NAME="${YDB_DATABASE_NAME:-guestbook-db}"
SERVICE_ACCOUNT_NAME="${SERVICE_ACCOUNT_NAME:-guestbook-sa}"
NETWORK_ID="${NETWORK_ID:-}"

json_field() {
  local field="$1"
  sed -n "s/.*\"$field\": \"\\([^\"]*\\)\".*/\\1/p" | head -n 1
}

DB_JSON="$(yc ydb database get "$DATABASE_NAME" --format json)"
FULL_ENDPOINT="$(printf '%s' "$DB_JSON" | json_field endpoint)"
if [[ -z "$FULL_ENDPOINT" || "$FULL_ENDPOINT" != *"/?database="* ]]; then
  echo "Unexpected YDB endpoint format: $FULL_ENDPOINT" >&2
  exit 1
fi
YDB_ENDPOINT="${FULL_ENDPOINT%%/\?database=*}"
YDB_DATABASE="${FULL_ENDPOINT#*/\?database=}"

SA_ID="$(yc iam service-account get --name "$SERVICE_ACCOUNT_NAME" --format json | json_field id)"

if ! REGISTRY_JSON="$(yc container registry get --name "$REGISTRY_NAME" --format json 2>/dev/null)"; then
  yc container registry create "$REGISTRY_NAME" >/dev/null
  REGISTRY_JSON="$(yc container registry get --name "$REGISTRY_NAME" --format json)"
  echo "Created registry $REGISTRY_NAME"
fi
REGISTRY_ID="$(printf '%s' "$REGISTRY_JSON" | json_field id)"
IMAGE_REF="cr.yandex/$REGISTRY_ID/guestbook-api:$IMAGE_TAG"

yc container registry configure-docker >/dev/null
docker build --provenance=false --sbom=false -t "$IMAGE_REF" "$BACKEND"
docker push "$IMAGE_REF"
echo "Pushed $IMAGE_REF"

CONTAINERS_JSON="$(yc serverless container list --format json)"

deploy_replica() {
  local name="$1"
  local replica="$2"
  local version="$3"

  if ! printf '%s' "$CONTAINERS_JSON" | grep -q "\"name\": \"$name\""; then
    yc serverless container create --name "$name" --description "Guestbook container $replica" >/dev/null
    echo "Created container $name"
  fi

  local environment="YDB_ENDPOINT=$YDB_ENDPOINT,YDB_DATABASE=$YDB_DATABASE,REPLICA_ID=$replica,BACKEND_VERSION=$version"
  local args=(
    serverless container revision deploy
    --container-name "$name"
    --image "$IMAGE_REF"
    --service-account-id "$SA_ID"
    --memory 256MB
    --execution-timeout 15s
    --concurrency 4
    --runtime http
    --environment "$environment"
  )
  if [[ -n "$NETWORK_ID" ]]; then
    args+=(--network-id "$NETWORK_ID")
  fi
  yc "${args[@]}" >/dev/null
  echo "Updated container $name: $replica v$version"
}

deploy_replica "$CONTAINER_A" "replica-a" "$VERSION_A"
deploy_replica "$CONTAINER_B" "replica-b" "$VERSION_B"
echo "Containers are up to date."
