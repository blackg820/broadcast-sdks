#!/usr/bin/env python3
"""Validates canonical openapi.yaml, emits openapi.json and Postman collection."""
import json
import re
import sys
from pathlib import Path
import yaml

ROOT = Path(__file__).resolve().parent.parent
YAML_PATH = ROOT / "docs/openapi/openapi.yaml"
JSON_PATH = ROOT / "docs/openapi/openapi.json"
POSTMAN_PATH = ROOT / "docs/postman/broadcast-saas.postman_collection.json"

raw = YAML_PATH.read_text(encoding="utf-8")

# Secret-leak guard
if re.search(r"bc_live_[0-9a-f]{32,}|:AA[A-Za-z0-9_-]{30,}", raw):
    sys.exit("FAIL: Real credential pattern detected in openapi.yaml!")

spec = yaml.safe_load(raw)
assert spec.get("openapi", "").startswith("3.0."), "Expected OpenAPI 3.0.x"
assert "paths" in spec and "components" in spec, "Missing paths or components"

# Verify every verified production route is documented with accurate auth
required_protected = {
    ("/api/broadcast", "post"),
    ("/api/status/{bot_id}", "get"),
    ("/api/stop", "post"),
    ("/api/bots", "get"),
    ("/api/campaigns", "get"),
    ("/api/campaigns/{id}", "get"),
    ("/api/integrations/cleanup", "put"),
}
for path, method in required_protected:
    op = spec["paths"].get(path, {}).get(method)
    assert op is not None, f"Missing documented operation: {method.upper()} {path}"
    assert op.get("security"), f"Protected operation missing security: {method.upper()} {path}"

# Write openapi.json
JSON_PATH.write_text(json.dumps(spec, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

# Generate Postman Collection v2.1 directly from canonical OpenAPI
items_by_tag = {}
for path, methods in spec["paths"].items():
    for method, op in methods.items():
        tag = (op.get("tags") or ["General"])[0]
        pm_path = re.sub(r"\{([^}]+)\}", r":\1", path)
        headers = [{"key": "Accept", "value": "application/json"}]
        if op.get("security"):
            headers.append({"key": "X-API-Key", "value": "{{BROADCAST_API_KEY}}"})
        if path == "/webhook/{webhook_id}":
            headers.append({"key": "X-Telegram-Bot-Api-Secret-Token", "value": "{{WEBHOOK_SECRET}}"})
        req = {
            "method": method.upper(),
            "header": headers,
            "url": {
                "raw": "{{BASE_URL}}" + pm_path,
                "host": ["{{BASE_URL}}"],
                "path": [seg for seg in pm_path.strip("/").split("/") if seg],
            },
        }
        if method in ("post", "put"):
            headers.append({"key": "Content-Type", "value": "application/json"})
            req["body"] = {"mode": "raw", "raw": "{}"}
        items_by_tag.setdefault(tag, []).append({
            "name": op.get("summary", f"{method.upper()} {path}"),
            "request": req,
        })

collection = {
    "info": {
        "name": f"{spec['info']['title']} v{spec['info']['version']}",
        "description": "Generated directly from canonical docs/openapi/openapi.yaml",
        "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json",
    },
    "variable": [
        {"key": "BASE_URL", "value": "https://broadcast.blackt.uk"},
        {"key": "BROADCAST_API_KEY", "value": "bc_live_your_api_key_here"},
        {"key": "WEBHOOK_SECRET", "value": "your_webhook_secret_here"},
    ],
    "item": [{"name": tag, "item": items} for tag, items in items_by_tag.items()],
}
POSTMAN_PATH.write_text(json.dumps(collection, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
print(f"OPENAPI_VALID_OK: {len(spec['paths'])} paths -> emitted openapi.json + postman collection")
