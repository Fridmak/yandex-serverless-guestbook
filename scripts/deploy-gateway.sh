#!/usr/bin/env bash
# Creates or updates the API Gateway that serves the frontend and backend API.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$ROOT/build"
GATEWAY_NAME="${GATEWAY_NAME:-guestbook-gateway}"
BUCKET_NAME="${BUCKET_NAME:-guestbook-frontend-b1g3s2vskfgfocba7pcd}"
FUNCTION_A="${FUNCTION_A:-guestbook-api-a}"
FUNCTION_B="${FUNCTION_B:-guestbook-api-b}"
SERVICE_ACCOUNT_NAME="${SERVICE_ACCOUNT_NAME:-guestbook-sa}"
CANARY_WEIGHT="${CANARY_WEIGHT:-50}"

mkdir -p "$BUILD"

json_field() {
  local field="$1"
  sed -n "s/.*\"$field\": \"\\([^\"]*\\)\".*/\\1/p" | head -n 1
}

SA_ID="$(yc iam service-account get --name "$SERVICE_ACCOUNT_NAME" --format json | json_field id)"
FUNCTION_A_ID="$(yc serverless function get --name "$FUNCTION_A" --format json | json_field id)"
FUNCTION_B_ID="$(yc serverless function get --name "$FUNCTION_B" --format json | json_field id)"
if [[ -z "$SA_ID" || -z "$FUNCTION_A_ID" || -z "$FUNCTION_B_ID" ]]; then
  echo "Failed to resolve service account or function IDs" >&2
  exit 1
fi

SPEC_PATH="$BUILD/api-gateway.yaml"
sed \
  -e "s|__SERVICE_ACCOUNT_ID__|$SA_ID|g" \
  -e "s|__BUCKET__|$BUCKET_NAME|g" \
  -e "s|__FUNCTION_ID_A__|$FUNCTION_A_ID|g" \
  -e "s|__FUNCTION_ID_B__|$FUNCTION_B_ID|g" \
  "$ROOT/infra/api-gateway.yaml.template" > "$SPEC_PATH"

GATEWAY_ID="$(yc serverless api-gateway list --format json \
  | tr '{' '\n' \
  | grep "\"name\": \"$GATEWAY_NAME\"" \
  | json_field id || true)"

if [[ -n "$GATEWAY_ID" ]]; then
  yc serverless api-gateway update \
    --id "$GATEWAY_ID" \
    --spec "$SPEC_PATH" \
    --canary-weight "$CANARY_WEIGHT" \
    --canary-variables "function_id=$FUNCTION_B_ID" >/dev/null
  echo "Updated API Gateway $GATEWAY_NAME ($GATEWAY_ID)"
else
  yc serverless api-gateway create \
    --name "$GATEWAY_NAME" \
    --spec "$SPEC_PATH" \
    --canary-weight "$CANARY_WEIGHT" \
    --canary-variables "function_id=$FUNCTION_B_ID" >/dev/null
  GATEWAY_ID="$(yc serverless api-gateway get --name "$GATEWAY_NAME" --format json | json_field id)"
  echo "Created API Gateway $GATEWAY_NAME ($GATEWAY_ID)"
fi

DOMAIN="$(yc serverless api-gateway get --id "$GATEWAY_ID" --format json | json_field domain)"
echo "Public URL: https://$DOMAIN"
