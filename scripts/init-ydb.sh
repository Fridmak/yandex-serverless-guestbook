#!/usr/bin/env bash
# Creates the guestbook schema in Yandex Managed Service for YDB using yc CLI.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DATABASE_NAME="${YDB_DATABASE_NAME:-guestbook-db}"

if [[ -z "${YDB_ENDPOINT:-}" || -z "${YDB_DATABASE:-}" ]]; then
  DB_JSON="$(yc ydb database get "$DATABASE_NAME" --format json)"
  FULL_ENDPOINT="$(printf '%s' "$DB_JSON" | sed -n 's/.*"endpoint": "\([^"]*\)".*/\1/p')"
  if [[ -z "$FULL_ENDPOINT" || "$FULL_ENDPOINT" != *"/?database="* ]]; then
    echo "Unexpected YDB endpoint format: $FULL_ENDPOINT" >&2
    exit 1
  fi
  YDB_ENDPOINT="${YDB_ENDPOINT:-${FULL_ENDPOINT%%/\?database=*}}"
  YDB_DATABASE="${YDB_DATABASE:-${FULL_ENDPOINT#*/\?database=}}"
  export YDB_ENDPOINT YDB_DATABASE
fi

if [[ -z "${YDB_TOKEN:-}" ]]; then
  YDB_TOKEN="$(yc iam create-token)"
  export YDB_TOKEN
fi

if command -v python3 >/dev/null 2>&1; then
  PYTHON_BIN="${PYTHON:-python3}"
else
  PYTHON_BIN="${PYTHON:-python}"
fi

DEPS="$ROOT/.tools/pydeps"
if [[ -d "$DEPS" ]]; then
  export PYTHONPATH="$DEPS${PYTHONPATH:+:$PYTHONPATH}"
fi
if ! "$PYTHON_BIN" -c "import ydb" >/dev/null 2>&1; then
  echo "Installing ydb SDK into .tools/pydeps..."
  mkdir -p "$DEPS"
  "$PYTHON_BIN" -m pip install --quiet --target "$DEPS" "ydb==3.40.1"
  export PYTHONPATH="$DEPS${PYTHONPATH:+:$PYTHONPATH}"
fi

echo "Initializing YDB schema in $YDB_DATABASE..."
"$PYTHON_BIN" "$ROOT/scripts/init_ydb.py"
