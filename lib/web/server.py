#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Local-only HTML console server for hop."""

import argparse
import hmac
import http.cookies
import json
import os
import secrets
import signal
import sys
import threading
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Dict, Optional
from urllib.parse import parse_qs, quote, unquote, urlsplit

_THIS_DIR = os.path.dirname(os.path.abspath(__file__))
if _THIS_DIR not in sys.path:
    sys.path.insert(0, _THIS_DIR)
import api  # noqa: E402

STATIC_DIR = os.environ.get("HOP_WEB_STATIC", os.path.join(_THIS_DIR, "static"))
INDEX_PATH = os.path.join(STATIC_DIR, "index.html")
STATIC_FILES = {
    "/static/app.js": ("app.js", "application/javascript; charset=utf-8"),
    "/static/style.css": ("style.css", "text/css; charset=utf-8"),
}
SECURITY_HEADERS = {
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
}
HTML_CSP = (
    "default-src 'self'; img-src 'self' data:; style-src 'self'; "
    "script-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'"
)


def security_headers(content_type: str, csp: Optional[str] = None) -> Dict[str, str]:
    """Build response headers with baseline protections."""
    headers = dict(SECURITY_HEADERS)
    headers["Content-Type"] = content_type
    if csp:
        headers["Content-Security-Policy"] = csp
    return headers


class HopWebHandler(BaseHTTPRequestHandler):
    """Authenticated local handler for static pages and JSON APIs."""

    token = ""
    server_version = "hop-web"
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt: str, *args: Any) -> None:
        """Keep request logs quiet during normal operation."""
        return

    def _parse(self) -> tuple:
        parsed = urlsplit(self.path)
        params = parse_qs(parsed.query, keep_blank_values=True)
        return parsed.path, params

    @staticmethod
    def _param(params: Dict[str, list], name: str, default: str = "") -> str:
        values = params.get(name)
        return unquote(values[0]) if values else default

    def _authorized(self) -> bool:
        raw = self.headers.get("Cookie")
        if not raw:
            return False
        cookie = http.cookies.SimpleCookie()
        try:
            cookie.load(raw)
        except http.cookies.CookieError:
            return False
        morsel = cookie.get("hop_session")
        return bool(morsel and hmac.compare_digest(morsel.value, self.token))

    def _send_bytes(
        self,
        status: int,
        body: bytes,
        content_type: str,
        extra_headers: Optional[Dict[str, str]] = None,
        csp: Optional[str] = None,
    ) -> None:
        self.send_response(status)
        headers = security_headers(content_type, csp)
        if extra_headers:
            headers.update(extra_headers)
        headers["Content-Length"] = str(len(body))
        for key, value in headers.items():
            self.send_header(key, value)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _send_json(self, status: int, payload: Any) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self._send_bytes(status, body, "application/json; charset=utf-8")

    def _send_error_json(self, status: int, message: str) -> None:
        self._send_json(status, api.error_payload(message))

    def _send_unauthorized(self) -> None:
        self._send_error_json(401, "authentication required; reopen the URL printed by hop web")

    def _serve_index(self) -> None:
        try:
            with open(INDEX_PATH, "rb") as handle:
                body = handle.read()
        except OSError as exc:
            self._send_error_json(500, f"missing web console HTML: {exc}")
            return
        self._send_bytes(200, body, "text/html; charset=utf-8", csp=HTML_CSP)

    def _serve_static(self, path: str) -> None:
        filename, content_type = STATIC_FILES[path]
        try:
            with open(os.path.join(STATIC_DIR, filename), "rb") as handle:
                body = handle.read()
        except OSError as exc:
            self._send_error_json(500, f"missing static asset: {exc}")
            return
        self._send_bytes(200, body, content_type)

    def do_GET(self) -> None:
        """Serve the page, static assets, and read-only API endpoints."""
        path, params = self._parse()
        if path == "/" and "token" in params:
            supplied = params["token"][0]
            if not hmac.compare_digest(supplied, self.token):
                self._send_unauthorized()
                return
            cookie = f"hop_session={self.token}; HttpOnly; SameSite=Strict; Path=/"
            self._send_bytes(
                303,
                b"",
                "text/plain; charset=utf-8",
                extra_headers={"Location": "/", "Set-Cookie": cookie},
            )
            return
        if not self._authorized():
            self._send_unauthorized()
            return
        if path == "/":
            self._serve_index()
            return
        if path in STATIC_FILES:
            self._serve_static(path)
            return
        try:
            if path == "/api/servers":
                self._send_json(200, api.get_servers())
            elif path == "/api/trust":
                self._send_json(200, api.get_trust())
            elif path == "/api/logs":
                raw_limit = self._param(params, "limit", "100")
                try:
                    limit = int(raw_limit)
                except ValueError as exc:
                    raise api.ApiError(400, "limit must be an integer") from exc
                self._send_json(200, api.get_logs(limit))
            elif path == "/api/log":
                log_id = self._param(params, "id")
                redact = self._param(params, "redact", "0") in ("1", "true", "yes")
                self._send_json(200, api.get_log(log_id, redact))
            elif path == "/api/sftp/list":
                server = self._param(params, "server")
                remote_path = self._param(params, "path", "")
                self._send_json(200, api.sftp_list(server, remote_path))
            elif path == "/api/sftp/download":
                server = self._param(params, "server")
                remote_path = self._param(params, "path")
                data, filename = api.sftp_download(server, remote_path)
                ascii_name = filename.encode("ascii", "replace").decode("ascii").replace('"', "_")
                disposition = (
                    f'attachment; filename="{ascii_name}"; '
                    f"filename*=UTF-8''{quote(filename, safe='')}"
                )
                self._send_bytes(
                    200,
                    data,
                    "application/octet-stream",
                    extra_headers={"Content-Disposition": disposition},
                )
            else:
                self._send_error_json(404, "not found")
        except api.ApiError as exc:
            self._send_error_json(exc.status, exc.message)
        except Exception as exc:  # pragma: no cover - defensive boundary
            sys.stderr.write(f"hop web: unexpected error: {exc}\n")
            self._send_error_json(500, "internal server error")

    def do_PUT(self) -> None:
        """Handle authenticated SFTP uploads."""
        path, params = self._parse()
        if not self._authorized():
            self._send_unauthorized()
            return
        if path != "/api/sftp/upload":
            self._send_error_json(404, "not found")
            return
        if self.headers.get("X-Hop-Request") != "1":
            self._send_error_json(400, "missing X-Hop-Request header")
            return
        raw_length = self.headers.get("Content-Length")
        if raw_length is None:
            self._send_error_json(411, "Content-Length is required")
            return
        try:
            length = int(raw_length)
        except ValueError:
            self._send_error_json(400, "invalid Content-Length")
            return
        if length < 0:
            self._send_error_json(400, "invalid Content-Length")
            return
        if length > api.MAX_UPLOAD_BYTES:
            self._send_error_json(413, f"file exceeds {api.MAX_UPLOAD_BYTES} bytes")
            return
        data = self.rfile.read(length)
        if len(data) != length:
            self._send_error_json(400, "incomplete upload body")
            return
        try:
            result = api.sftp_upload(
                self._param(params, "server"),
                self._param(params, "dir", ""),
                self._param(params, "name"),
                data,
            )
            self._send_json(200, result)
        except api.ApiError as exc:
            self._send_error_json(exc.status, exc.message)
        except Exception as exc:  # pragma: no cover - defensive boundary
            sys.stderr.write(f"hop web: unexpected upload error: {exc}\n")
            self._send_error_json(500, "internal server error")

    def do_POST(self) -> None:
        """Reject unsupported write methods explicitly."""
        self._send_error_json(405, "method not allowed")


def parse_args(argv: list) -> argparse.Namespace:
    """Parse server options."""
    parser = argparse.ArgumentParser(description="hop local HTML console")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--open", action="store_true")
    args = parser.parse_args(argv)
    if args.port < 0 or args.port > 65535:
        parser.error("--port must be 0-65535")
    return args


def main() -> int:
    """Start the local server and print its authenticated URL."""
    args = parse_args(sys.argv[1:])
    token = secrets.token_urlsafe(24)
    HopWebHandler.token = token
    try:
        server = ThreadingHTTPServer(("127.0.0.1", args.port), HopWebHandler)
    except OSError as exc:
        sys.stderr.write(f"hop web: cannot bind 127.0.0.1:{args.port}: {exc}\n")
        return 1
    server.daemon_threads = True
    port = server.server_address[1]
    url = f"http://127.0.0.1:{port}/?token={token}"
    print(f"hop web: {url}", flush=True)
    sys.stderr.write("Local only (127.0.0.1). Press Ctrl+C to stop.\n")
    sys.stderr.flush()
    if args.open:
        threading.Timer(0.2, webbrowser.open, args=(url,)).start()

    def stop(_signum: int, _frame: Any) -> None:
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, stop)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
