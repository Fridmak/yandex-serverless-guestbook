"""HTTP wrapper that runs the guestbook handler inside Serverless Containers."""

from __future__ import annotations

import base64
import json
import os
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qsl, urlparse

from app import handler


class RequestHandler(BaseHTTPRequestHandler):
    """Adapt standard HTTP requests to the Cloud Functions event format."""

    def _handle(self) -> None:
        parsed = urlparse(self.path)
        content_length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(content_length) if content_length > 0 else b""
        event = {
            "httpMethod": self.command,
            "path": parsed.path,
            "queryStringParameters": dict(parse_qsl(parsed.query)) or None,
            "headers": {key.lower(): value for key, value in self.headers.items()},
            "body": body.decode("utf-8") if body else None,
            "isBase64Encoded": False,
        }
        try:
            response = handler(event, None)
        except Exception:  # noqa: BLE001 - keep container responses JSON
            traceback.print_exc()
            response = {
                "statusCode": 500,
                "headers": {"Content-Type": "application/json; charset=utf-8"},
                "body": json.dumps({"error": "internal_error"}),
                "isBase64Encoded": False,
            }

        status = int(response.get("statusCode", 200))
        payload = response.get("body") or ""
        if response.get("isBase64Encoded"):
            payload_bytes = base64.b64decode(payload)
        else:
            payload_bytes = str(payload).encode("utf-8")

        self.send_response(status)
        for header, value in (response.get("headers") or {}).items():
            self.send_header(str(header), str(value))
        self.send_header("Content-Length", str(len(payload_bytes)))
        self.end_headers()
        if self.command != "HEAD" and payload_bytes:
            self.wfile.write(payload_bytes)

    do_GET = _handle
    do_POST = _handle
    do_OPTIONS = _handle
    do_HEAD = _handle

    def log_message(self, format: str, *args: object) -> None:
        """Print access logs to stdout for Cloud Logging."""
        print(format % args, flush=True)


def main() -> None:
    """Start the HTTP server on the port injected by Serverless Containers."""
    port = int(os.environ.get("PORT", "8080"))
    server = ThreadingHTTPServer(("0.0.0.0", port), RequestHandler)
    print(f"Guestbook container listening on 0.0.0.0:{port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
