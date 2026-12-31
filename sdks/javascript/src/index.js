import crypto from "node:crypto";

const SDK_USER_AGENT = "broadcast-sdk-javascript/3.0.0";
const LOOPBACK_HOSTS = new Set(["127.0.0.1", "localhost", "::1", "[::1]"]);

export class BroadcastError extends Error {
  constructor(message, statusCode = 0, payload = {}) {
    super(message);
    this.name = this.constructor.name;
    this.statusCode = statusCode;
    this.payload = payload;
  }
}
export class AuthenticationError extends BroadcastError {}
export class AuthorizationError extends BroadcastError {}
export class ValidationError extends BroadcastError {}
export class NotFoundError extends BroadcastError {}
export class ConflictError extends BroadcastError {}
export class ServerError extends BroadcastError {}
export class NetworkError extends BroadcastError {}
export class RateLimitError extends BroadcastError {
  constructor(message, retryAfter = null, payload = {}) {
    super(message, 429, payload);
    this.retryAfter = retryAfter;
  }
}

function validateBaseUrl(raw) {
  const cleaned = String(raw || "").trim().replace(/\/+$/, "");
  let parsed;
  try {
    parsed = new URL(cleaned);
  } catch {
    throw new ValidationError("baseUrl must be a valid https:// URL", 400);
  }
  if (parsed.protocol !== "https:" && parsed.protocol !== "http:") {
    throw new ValidationError("baseUrl must use https:// (or http:// for localhost only)", 400);
  }
  if (parsed.username || parsed.password) {
    throw new ValidationError("baseUrl must not contain embedded credentials", 400);
  }
  if (parsed.protocol === "http:" && !LOOPBACK_HOSTS.has(parsed.hostname.toLowerCase())) {
    throw new ValidationError("HTTPS is required for non-localhost baseUrl", 400);
  }
  return cleaned;
}

export class Configuration {
  constructor({ apiKey = process.env.BROADCAST_API_KEY, baseUrl = "https://broadcast.blackt.uk", timeoutMs = 30000, maxGetRetries = 2, lang = null } = {}) {
    if (!apiKey || !String(apiKey).trim()) throw new AuthenticationError("API key is required", 401);
    this.apiKey = String(apiKey).trim();
    this.baseUrl = validateBaseUrl(baseUrl);
    this.timeoutMs = timeoutMs;
    this.maxGetRetries = Math.max(0, Number(maxGetRetries) || 0);
    this.lang = lang || null;
  }
  toJSON() { return { baseUrl: this.baseUrl, apiKey: "[REDACTED]" }; }
  [Symbol.for("nodejs.util.inspect.custom")]() { return `Configuration { baseUrl: '${this.baseUrl}', apiKey: '[REDACTED]' }`; }
}

export class WebhookVerifier {
  static verifyTelegramSecret(received, expected) {
    if (!received || !expected) return false;
    const a = crypto.createHash("sha256").update(received).digest();
    const b = crypto.createHash("sha256").update(expected).digest();
    return crypto.timingSafeEqual(a, b);
  }
  static verifyCleanupSignature(rawBody, timestamp, signature, secret, maxSkew = 300) {
    if (!secret || !/^\d+$/.test(timestamp) || !signature.startsWith("sha256=")) return false;
    if (Math.abs(Math.floor(Date.now() / 1000) - Number(timestamp)) > maxSkew) return false;
    const expected = "sha256=" + crypto.createHmac("sha256", secret).update(`${timestamp}.${rawBody}`).digest("hex");
    return expected.length === signature.length && crypto.timingSafeEqual(Buffer.from(expected), Buffer.from(signature.toLowerCase()));
  }
}

export class BroadcastClient {
  constructor(opts) {
    this.config = opts instanceof Configuration ? opts : new Configuration(opts);
    this.broadcast = {
      send: (payload) => this._req("POST", "/api/broadcast", { process: "run", ...payload }),
      getStatus: (botId, lang = "en") => this._req("GET", `/api/status/${encodeURIComponent(botId)}?lang=${encodeURIComponent(lang)}`),
      stop: ({ botId, token, lang = "en" } = {}) => this._req("POST", "/api/stop", { ...(botId ? { bot_id: botId } : {}), ...(token ? { token } : {}), lang }),
    };
    this.bots = { list: () => this._req("GET", "/api/bots") };
    this.campaigns = { list: () => this._req("GET", "/api/campaigns"), get: (id) => this._req("GET", `/api/campaigns/${encodeURIComponent(id)}`) };
    this.integrations = { configureCleanup: (enabled, callbackUrl = "", secret = "") => this._req("PUT", "/api/integrations/cleanup", { enabled, callback_url: callbackUrl, secret }) };
  }
  toJSON() { return { baseUrl: this.config.baseUrl, apiKey: "[REDACTED]" }; }
  [Symbol.for("nodejs.util.inspect.custom")]() { return `BroadcastClient { baseUrl: '${this.config.baseUrl}', apiKey: '[REDACTED]' }`; }
  health() { return this._req("GET", "/health", null, false); }
  getTypes() { return this._req("GET", "/api/types", null, false); }
  getLanguages() { return this._req("GET", "/api/languages", null, false); }

  async _req(method, path, body = null, auth = true) {
    method = method.toUpperCase();
    // Non-idempotent operations (POST/PUT/PATCH/DELETE) are NEVER auto-retried.
    const canRetry = method === "GET";
    const attempts = canRetry ? 1 + this.config.maxGetRetries : 1;
    for (let i = 0; i < attempts; i++) {
      const headers = {
        Accept: "application/json",
        "User-Agent": SDK_USER_AGENT,
        ...(this.config.lang ? { "X-Lang": this.config.lang } : {}),
        ...(auth ? { "X-API-Key": this.config.apiKey } : {}),
        ...(body !== null ? { "Content-Type": "application/json" } : {}),
      };
      let res;
      try {
        res = await fetch(this.config.baseUrl + path, {
          method,
          headers,
          body: body !== null ? JSON.stringify(body) : undefined,
          signal: AbortSignal.timeout(this.config.timeoutMs),
          redirect: "error",
        });
      } catch (err) {
        const msg = err && err.message ? err.message : "Network error";
        if (canRetry && i + 1 < attempts && !/redirect/i.test(msg)) {
          await new Promise((r) => setTimeout(r, Math.min(200 * (2 ** i) + Math.floor(Math.random() * 80), 5000)));
          continue;
        }
        throw new NetworkError(msg, 0);
      }
      if (res.status >= 300 && res.status < 400) {
        throw new BroadcastError(`Unexpected redirect HTTP ${res.status}; redirects are disabled`, res.status);
      }
      const raw = await res.text();
      let data = {};
      if (raw.trim()) {
        try {
          data = JSON.parse(raw);
        } catch {
          if (res.ok) throw new BroadcastError("Malformed JSON response from server", res.status);
          data = { raw: raw.slice(0, 256) };
        }
      }
      if (res.ok) return data;
      const ra = Number(res.headers.get("retry-after") || 0) || null;
      if (canRetry && (res.status === 429 || res.status >= 500) && i + 1 < attempts) {
        const delay = Math.min((ra ? ra * 200 : 200 * (2 ** i)) + Math.floor(Math.random() * 80), 5000);
        await new Promise((r) => setTimeout(r, delay));
        continue;
      }
      const msg = data.message || `HTTP ${res.status}`;
      if (res.status === 401) throw new AuthenticationError(msg, 401, data);
      if (res.status === 403) throw new AuthorizationError(msg, 403, data);
      if (res.status === 400 || res.status === 422) throw new ValidationError(msg, res.status, data);
      if (res.status === 404) throw new NotFoundError(msg, 404, data);
      if (res.status === 409) throw new ConflictError(msg, 409, data);
      if (res.status === 429) throw new RateLimitError(msg, ra, data);
      if (res.status >= 500) throw new ServerError(msg, res.status, data);
      throw new BroadcastError(msg, res.status, data);
    }
    throw new NetworkError("Request failed", 0);
  }
}
