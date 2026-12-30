#!/usr/bin/env bash
# Uploads the static frontend files to the Yandex Object Storage bucket.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUCKET_NAME="${BUCKET_NAME:-guestbook-frontend-b1g3s2vskfgfocba7pcd}"
FRONTEND="$ROOT/frontend"

upload() {
  local key="$1"
  local content_type="$2"
  yc storage s3api put-object \
    --bucket "$BUCKET_NAME" \
    --key "$key" \
    --body "$FRONTEND/$key" \
    --content-type "$content_type" >/dev/null
  echo "Uploaded $key to $BUCKET_NAME"
}

upload "index.html" "text/html; charset=utf-8"
upload "app.js" "application/javascript; charset=utf-8"
upload "styles.css" "text/css; charset=utf-8"
upload "assets/fonts/manrope-lat.woff2" "font/woff2"
upload "assets/fonts/manrope-cyr.woff2" "font/woff2"
upload "assets/fonts/manrope-cyr-ext.woff2" "font/woff2"
