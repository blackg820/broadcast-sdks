#!/usr/bin/env python3
"""Shared controlled HTTP mock server for 12-language Broadcast SaaS SDK conformance tests."""
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

TENANT_KEYS = {
    "bc_live_test_key": "tenant_demo",
    "bc_live_test_key_tenant_b": "tenant_beta",
}
POST_500_COUNT = 0


class ConformanceHandler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def _send(self, code: int, obj: dict, extra_headers: dict | None = None):
        body = json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        if extra_headers:
            for k, v in extra_headers.items():
                self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _auth(self) -> str | None:
        key = self.headers.get("X-API-Key", "")
        tenant = TENANT_KEYS.get(key)
        if not tenant:
            self._send(401, {"status": 401, "message": "Invalid API credential"})
            return None
        return tenant

    def do_GET(self):
        p = self.path.split("?")[0]
        if p == "/health":
            return self._send(200, {"status": "ok", "service": "broadcast-api", "version": "3.0.0-multitenant", "timestamp": "2026-12-31T08:00:00Z"})
        if p == "/api/types":
            return self._send(200, {"types": [{"type": "copymessage", "name": "Copy", "supports_pin": True, "supports_inline": True}]})
        if p == "/api/languages":
            return self._send(200, {"languages": [{"code": "en", "name": "English", "native": "English", "rtl": False}, {"code": "ar", "name": "Arabic", "native": "العربية", "rtl": True}]})
        if p == "/redirect-test":
            self.send_response(302)
            self.send_header("Location", "https://evil.example/steal")
            self.end_headers()
            return
        if p == "/_test/post500-count":
            return self._send(200, {"count": POST_500_COUNT})
        tenant = self._auth()
        if not tenant:
            return
        if p == "/api/bots":
            return self._send(200, {"status": 200, "bots": [{"bot_record_id": f"bot_{tenant}", "tenant_id": tenant, "telegram_bot_id": "123456789", "username": f"{tenant}_bot", "webhook_id": f"wh_{tenant}", "status": "active"}]})
        if p == "/api/status/123456789":
            return self._send(200, {"bot_id": "123456789", "tenant_id": tenant, "running": False, "message": "No active broadcast"})
        if p == "/api/status/403bot":
            return self._send(403, {"status": 403, "message": "Bot owned by another tenant"})
        if p == "/api/status/429bot":
            return self._send(429, {"status": 429, "message": "Rate limit exceeded"}, {"Retry-After": "1", "X-RateLimit-Limit": "60", "X-RateLimit-Remaining": "0"})
        if p == "/api/status/500bot":
            return self._send(500, {"status": 500, "message": "Internal server error"})
        if p == "/api/status/malformed":
            raw = b"{not-valid-json"
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
            return
        if p == "/api/campaigns":
            return self._send(200, {"status": 200, "campaigns": [{"campaign_id": "cmp_1", "tenant_id": tenant, "telegram_bot_id": "123456789", "type": "copymessage", "status": "completed", "sent": 10, "failed": 0}]})
        if p == "/api/campaigns/cmp_1":
            return self._send(200, {"status": 200, "campaign": {"campaign_id": "cmp_1", "tenant_id": tenant, "telegram_bot_id": "123456789", "type": "copymessage", "status": "completed"}})
        self._send(404, {"status": 404, "message": "Not found"})

    def do_POST(self):
        global POST_500_COUNT
        tenant = self._auth()
        if not tenant:
            return
        n = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(n) if n > 0 else b"{}"
        try:
            body = json.loads(raw.decode("utf-8"))
        except Exception:
            return self._send(400, {"status": 400, "message": "Invalid JSON"})
        if self.path == "/api/broadcast":
            if body.get("type") == "trigger_500":
                POST_500_COUNT += 1
                return self._send(500, {"status": 500, "message": "Simulated server error on POST"})
            if not body.get("token"):
                return self._send(400, {"status": 400, "message": "token is required"})
            return self._send(200, {"status": 200, "message": "Broadcast queued", "bot_id": "123456789", "campaign_id": "cmp_new", "tenant_id": tenant})
        if self.path == "/api/stop":
            return self._send(200, {"status": 200, "message": "Broadcast stop requested", "bot_id": str(body.get("bot_id", "123456789"))})
        self._send(404, {"status": 404, "message": "Not found"})

    def do_PUT(self):
        tenant = self._auth()
        if not tenant:
            return
        n = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(n) if n > 0 else b"{}"
        try:
            body = json.loads(raw.decode("utf-8"))
        except Exception:
            return self._send(400, {"status": 400, "message": "Invalid JSON"})
        if self.path == "/api/integrations/cleanup":
            return self._send(200, {"status": 200, "enabled": bool(body.get("enabled", False)), "tenant_id": tenant})
        self._send(404, {"status": 404, "message": "Not found"})


if __name__ == "__main__":
    port = int(os.environ.get("MOCK_PORT", sys.argv[1] if len(sys.argv) > 1 else "18089"))
    srv = HTTPServer(("127.0.0.1", port), ConformanceHandler)
    print(f"MOCK_READY http://127.0.0.1:{port}", flush=True)
    srv.serve_forever()
