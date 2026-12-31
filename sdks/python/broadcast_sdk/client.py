import json, os, random, ssl, time, urllib.error, urllib.parse, urllib.request
from dataclasses import dataclass
from .exceptions import (
    BroadcastError, AuthenticationError, AuthorizationError, ValidationError,
    NotFoundError, ConflictError, RateLimitError, ServerError, NetworkError,
)

SDK_USER_AGENT = "broadcast-sdk-python/3.0.0"
_LOOPBACK_HOSTS = {"127.0.0.1", "localhost", "::1"}


def _validate_base_url(url: str) -> str:
    cleaned = url.strip().rstrip("/")
    parsed = urllib.parse.urlparse(cleaned)
    if parsed.scheme not in ("https", "http"):
        raise ValidationError("base_url must use https:// (or http:// for localhost only)", 400)
    if parsed.username or parsed.password:
        raise ValidationError("base_url must not contain embedded credentials", 400)
    if not parsed.hostname:
        raise ValidationError("base_url must include a valid host", 400)
    if parsed.scheme == "http" and parsed.hostname.lower() not in _LOOPBACK_HOSTS:
        raise ValidationError("HTTPS is required for non-localhost base_url", 400)
    return cleaned


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise BroadcastError(f"Unexpected redirect HTTP {code}; redirects are disabled to prevent credential leakage", code)


@dataclass
class Configuration:
    api_key: str | None = None
    base_url: str = "https://broadcast.blackt.uk"
    timeout: float = 30.0
    max_get_retries: int = 2
    verify_tls: bool = True
    lang: str | None = None

    def __post_init__(self):
        k = (self.api_key or os.getenv("BROADCAST_API_KEY") or "").strip()
        if not k:
            raise AuthenticationError("API key is required", 401)
        self.api_key = k
        self.base_url = _validate_base_url(self.base_url)

    def __repr__(self) -> str:
        return f"Configuration(base_url={self.base_url!r}, api_key='[REDACTED]')"


class HttpTransport:
    def __init__(self, cfg: Configuration):
        self._cfg = cfg
        self._ssl = ssl.create_default_context() if cfg.verify_tls else ssl._create_unverified_context()
        self._opener = urllib.request.build_opener(
            urllib.request.HTTPSHandler(context=self._ssl),
            _NoRedirectHandler(),
        )

    def request(self, method: str, path: str, body: dict | None = None, auth: bool = True) -> dict:
        method = method.upper()
        # Non-idempotent operations (POST/PUT/PATCH/DELETE) are NEVER auto-retried.
        can_retry = method == "GET"
        attempts = (1 + max(0, self._cfg.max_get_retries)) if can_retry else 1
        data = json.dumps(body).encode("utf-8") if body is not None else None
        for i in range(attempts):
            headers = {"Accept": "application/json", "User-Agent": SDK_USER_AGENT}
            if self._cfg.lang:
                headers["X-Lang"] = self._cfg.lang
            if auth:
                headers["X-API-Key"] = self._cfg.api_key
            if data is not None:
                headers["Content-Type"] = "application/json"
            req = urllib.request.Request(self._cfg.base_url + path, data=data, headers=headers, method=method)
            try:
                with self._opener.open(req, timeout=self._cfg.timeout) as resp:
                    raw = resp.read().decode("utf-8", errors="replace")
                    if not raw.strip():
                        return {}
                    try:
                        return json.loads(raw)
                    except json.JSONDecodeError:
                        raise BroadcastError("Malformed JSON response from server", resp.status) from None
            except BroadcastError:
                raise
            except urllib.error.HTTPError as e:
                if 300 <= e.code < 400:
                    raise BroadcastError(f"Unexpected redirect HTTP {e.code}; redirects are disabled", e.code) from None
                raw = e.read().decode("utf-8", errors="replace")
                try:
                    payload = json.loads(raw)
                except Exception:
                    payload = {"raw": raw[:256]}
                msg = str(payload.get("message") or f"HTTP {e.code}")
                ra = int(e.headers["Retry-After"]) if e.headers.get("Retry-After", "").isdigit() else None
                if can_retry and (e.code == 429 or e.code >= 500) and i + 1 < attempts:
                    base_delay = ra if ra is not None else (0.2 * (2 ** i))
                    jitter = random.uniform(0.0, 0.1)
                    time.sleep(min(base_delay + jitter, 5.0))
                    continue
                exc_map = {401: AuthenticationError, 403: AuthorizationError, 400: ValidationError, 422: ValidationError, 404: NotFoundError, 409: ConflictError}
                if e.code == 429:
                    raise RateLimitError(msg, ra, payload) from None
                if e.code >= 500:
                    raise ServerError(msg, e.code, payload) from None
                raise exc_map.get(e.code, BroadcastError)(msg, e.code, payload) from None
            except urllib.error.URLError as e:
                if can_retry and i + 1 < attempts:
                    time.sleep(0.2 * (2 ** i) + random.uniform(0.0, 0.1))
                    continue
                raise NetworkError(f"Network error: {e.reason}", 0) from None
        raise NetworkError("Request failed", 0)


class BroadcastService:
    def __init__(self, http: HttpTransport): self._http = http
    def send(self, payload: dict) -> dict:
        b = dict(payload); b.setdefault("process", "run"); return self._http.request("POST", "/api/broadcast", b)
    def get_status(self, bot_id: str, lang: str = "en") -> dict:
        return self._http.request("GET", f"/api/status/{urllib.parse.quote(str(bot_id), safe='')}?lang={urllib.parse.quote(lang, safe='')}")
    def stop(self, bot_id: str | None = None, token: str | None = None, lang: str = "en") -> dict:
        b: dict = {"lang": lang}
        if bot_id: b["bot_id"] = bot_id
        if token: b["token"] = token
        return self._http.request("POST", "/api/stop", b)


class BotService:
    def __init__(self, http: HttpTransport): self._http = http
    def list(self) -> dict: return self._http.request("GET", "/api/bots")


class CampaignService:
    def __init__(self, http: HttpTransport): self._http = http
    def list(self) -> dict: return self._http.request("GET", "/api/campaigns")
    def get(self, cid: str) -> dict: return self._http.request("GET", f"/api/campaigns/{urllib.parse.quote(str(cid), safe='')}")


class IntegrationService:
    def __init__(self, http: HttpTransport): self._http = http
    def configure_cleanup(self, enabled: bool, callback_url: str = "", secret: str = "") -> dict:
        return self._http.request("PUT", "/api/integrations/cleanup", {"enabled": enabled, "callback_url": callback_url, "secret": secret})


class BroadcastClient:
    def __init__(self, api_key: str | None = None, config: Configuration | None = None):
        self._cfg = config or Configuration(api_key=api_key)
        self._http = HttpTransport(self._cfg)
        self.broadcast = BroadcastService(self._http)
        self.bots = BotService(self._http)
        self.campaigns = CampaignService(self._http)
        self.integrations = IntegrationService(self._http)

    def __repr__(self) -> str:
        return f"BroadcastClient(base_url={self._cfg.base_url!r}, api_key='[REDACTED]')"

    def __enter__(self) -> "BroadcastClient":
        return self

    def __exit__(self, exc_type, exc, tb) -> None:
        return None

    def health(self) -> dict: return self._http.request("GET", "/health", auth=False)
    def get_types(self) -> dict: return self._http.request("GET", "/api/types", auth=False)
    def get_languages(self) -> dict: return self._http.request("GET", "/api/languages", auth=False)
