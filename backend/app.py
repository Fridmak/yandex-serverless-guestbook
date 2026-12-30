"""HTTP API for the serverless guestbook.

The module is shared by Yandex Cloud Functions (``app.handler``) and by the
optional Serverless Containers wrapper (``server.py``).  Every response carries
the replica and backend version that handled the request so the frontend can
show which API Gateway branch served it.
"""

from __future__ import annotations

import datetime as dt
import json
import os
import traceback
import uuid
from typing import Any

import ydb

REPLICA_ID = os.environ.get("REPLICA_ID", "unknown")
BACKEND_VERSION = os.environ.get("BACKEND_VERSION", "dev")

_driver: ydb.Driver | None = None
_pool: ydb.QuerySessionPool | None = None


def _get_pool() -> ydb.QuerySessionPool:
    """Create and cache the YDB driver and query pool for the current instance."""
    global _driver, _pool
    if _pool is None:
        endpoint = os.environ.get("YDB_ENDPOINT", "").strip()
        database = os.environ.get("YDB_DATABASE", "").strip()
        if not endpoint or not database:
            raise RuntimeError("YDB_ENDPOINT and YDB_DATABASE must be configured")

        _driver = ydb.Driver(
            endpoint=endpoint,
            database=database,
            credentials=ydb.iam.MetadataUrlCredentials(),
        )
        _driver.wait(fail_fast=True, timeout=10)
        _pool = ydb.QuerySessionPool(_driver)
    return _pool


def _now_utc_naive() -> dt.datetime:
    """Return current UTC time without tzinfo, as expected by YDB Timestamp."""
    return dt.datetime.now(dt.timezone.utc).replace(tzinfo=None)


def _format_timestamp(value: Any) -> str:
    """Serialize a YDB Timestamp value as an ISO-8601 UTC string."""
    if isinstance(value, dt.datetime):
        if value.tzinfo is None:
            value = value.replace(tzinfo=dt.timezone.utc)
        return value.astimezone(dt.timezone.utc).isoformat().replace("+00:00", "Z")
    return str(value)


def _base_payload(**extra: Any) -> dict[str, Any]:
    """Build a response payload with replica metadata included."""
    payload: dict[str, Any] = {
        "replica": REPLICA_ID,
        "backend_version": BACKEND_VERSION,
        "timestamp": _format_timestamp(_now_utc_naive()),
    }
    payload.update(extra)
    return payload


def _response(status_code: int, payload: dict[str, Any]) -> dict[str, Any]:
    """Create an API Gateway compatible HTTP response."""
    return {
        "statusCode": status_code,
        "headers": {
            "Content-Type": "application/json; charset=utf-8",
            "Cache-Control": "no-store",
            "Access-Control-Allow-Origin": "*",
            "Access-Control-Allow-Headers": "Content-Type",
            "Access-Control-Allow-Methods": "GET,POST,OPTIONS",
        },
        "body": json.dumps(payload, ensure_ascii=False),
        "isBase64Encoded": False,
    }


def _parse_body(event: dict[str, Any]) -> dict[str, Any]:
    """Decode a JSON object from an API Gateway event body."""
    raw = event.get("body") or ""
    if event.get("isBase64Encoded"):
        import base64

        raw = base64.b64decode(raw).decode("utf-8")
    if not raw.strip():
        raise ValueError("Request body is empty")
    data = json.loads(raw)
    if not isinstance(data, dict):
        raise ValueError("Request body must be a JSON object")
    return data


def _clean_text(value: Any, field: str, max_length: int, required: bool = True) -> str:
    """Trim and validate a text field."""
    if value is None:
        text = ""
    elif isinstance(value, str):
        text = value.strip()
    else:
        raise ValueError(f"Field '{field}' must be a string")
    if required and not text:
        raise ValueError(f"Field '{field}' is required")
    if len(text) > max_length:
        raise ValueError(f"Field '{field}' must be at most {max_length} characters")
    return text


def _list_messages(pool: ydb.QuerySessionPool) -> list[dict[str, Any]]:
    """Read the newest messages from YDB."""
    result_sets = pool.execute_with_retries(
        """
        SELECT id, author, text, created_at
        FROM messages
        ORDER BY created_at DESC
        LIMIT 100;
        """
    )
    rows = result_sets[0].rows if result_sets else []
    return [
        {
            "id": row.id,
            "author": row.author,
            "text": row.text,
            "created_at": _format_timestamp(row.created_at),
        }
        for row in rows
    ]


def _create_message(pool: ydb.QuerySessionPool, data: dict[str, Any]) -> dict[str, Any]:
    """Validate and insert one guestbook message into YDB."""
    author = _clean_text(data.get("author"), "author", 80)
    text = _clean_text(data.get("text"), "text", 1000)
    message = {
        "id": uuid.uuid4().hex,
        "author": author,
        "text": text,
        "created_at": _format_timestamp(_now_utc_naive()),
    }
    pool.execute_with_retries(
        """
        DECLARE $id AS Utf8;
        DECLARE $author AS Utf8;
        DECLARE $text AS Utf8;
        DECLARE $created_at AS Timestamp;

        UPSERT INTO messages (id, author, text, created_at)
        VALUES ($id, $author, $text, $created_at);
        """,
        {
            "$id": message["id"],
            "$author": message["author"],
            "$text": message["text"],
            "$created_at": dt.datetime.fromisoformat(message["created_at"].replace("Z", "+00:00")).replace(tzinfo=None),
        },
    )
    return message


def _handle(event: dict[str, Any]) -> dict[str, Any]:
    """Route an API Gateway event to the corresponding operation."""
    method = str(event.get("httpMethod") or event.get("method") or "GET").upper()
    params = event.get("params")
    proxy = params.get("proxy") if isinstance(params, dict) else None
    if proxy:
        path = ("/" + str(proxy).lstrip("/")).rstrip("/") or "/"
    else:
        raw_path = str(event.get("path") or event.get("url") or "/").split("?", 1)[0]
        path = raw_path.rstrip("/") or "/"

    if method == "OPTIONS":
        return {
            "statusCode": 204,
            "headers": {
                "Access-Control-Allow-Origin": "*",
                "Access-Control-Allow-Headers": "Content-Type",
                "Access-Control-Allow-Methods": "GET,POST,OPTIONS",
                "Cache-Control": "no-store",
            },
            "body": "",
            "isBase64Encoded": False,
        }

    if method == "GET" and (path == "/health" or path.endswith("/health") or path == "/api/replica" or path.endswith("/replica")):
        return _response(200, _base_payload(status="ok"))

    if method == "GET" and (path == "/messages" or path.endswith("/messages")):
        pool = _get_pool()
        messages = _list_messages(pool)
        return _response(200, _base_payload(messages=messages, count=len(messages)))

    if method == "POST" and (path == "/messages" or path.endswith("/messages")):
        try:
            data = _parse_body(event)
            message = _create_message(_get_pool(), data)
        except (ValueError, json.JSONDecodeError) as exc:
            return _response(400, _base_payload(error="bad_request", message=str(exc)))
        return _response(201, _base_payload(message=message))

    return _response(404, _base_payload(error="not_found", path=path, method=method))


def handler(event: dict[str, Any], context: Any = None) -> dict[str, Any]:
    """Cloud Functions entry point.

    Args:
        event: API Gateway request event.
        context: Cloud Functions invocation context (unused).

    Returns:
        API Gateway response dictionary with JSON body and replica headers.
    """
    try:
        return _handle(event)
    except Exception as exc:  # noqa: BLE001 - keep the function responding with JSON
        traceback.print_exc()
        return _response(
            500,
            _base_payload(error="internal_error", message="Internal server error", detail=str(exc)),
        )
