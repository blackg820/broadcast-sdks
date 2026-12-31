import crypto from "node:crypto";

const SDK_USER_AGENT = "broadcast-sdk-typescript/3.0.0";
const LOOPBACK_HOSTS = new Set(["127.0.0.1", "localhost", "::1", "[::1]"]);

export interface BroadcastConfig {
  apiKey?: string;
  baseUrl?: string;
  timeoutMs?: number;
  maxGetRetries?: number;
  lang?: string;
}
export interface BroadcastPayload {
  token: string;
  type: string;
  users_url?: string;
  process?: "run" | "stop";
  update: Record<string, unknown>;
  lang?: string;
  speed?: number;
  pin?: boolean;
  source_bot_id?: number;
}
export interface BroadcastResponse { status: number; message: string; bot_id?: string; campaign_id?: string; }
export interface StatusResponse { bot_id: string; running: boolean; message: string; tenant_id?: string; }

export class BroadcastError extends Error {
  constructor(message: string, public readonly statusCode = 0, public readonly payload: Record<string, unknown> = {}) {
    super(message);
    this.name = this.constructor.name;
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
  constructor(message: string, public readonly retryAfter: number | null = null, payload: Record<string, unknown> = {}) {
    super(message, 429, payload);
  }
}

function validateBaseUrl(raw: string): string {
  const cleaned = raw.trim().replace(/\/+$/, "");
  let parsed: URL;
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

export class WebhookVerifier {
  static verifyTelegramSecret(received: string, expected: string): boolean {
    if (!received || !expected) return false;
    return crypto.timingSafeEqual(
      crypto.createHash("sha256").update(received).digest(),
      crypto.createHash("sha256").update(expected).digest(),
    );
  }

  static verifyCleanupSignature(rawBody: string, timestamp: string, signature: string, secret: string, maxSkew = 300): boolean {
    if (!secret || !/^\d+$/.test(timestamp) || !signature.startsWith("sha256=")) return false;
    if (Math.abs(Math.floor(Date.now() / 1000) - Number(timestamp)) > maxSkew) return false;
    const expected = "sha256=" + crypto.createHmac("sha256", secret).update(`${timestamp}.${rawBody}`).digest("hex");
    return expected.length === signature.length && crypto.timingSafeEqual(Buffer.from(expected), Buffer.from(signature.toLowerCase()));
  }
}

export class BroadcastClient {
  private readonly apiKey: string;
  private readonly baseUrl: string;
  private readonly timeoutMs: number;
  private readonly maxGetRetries: number;
  private readonly lang?: string;

  constructor(cfg: BroadcastConfig = {}) {
    const key = (cfg.apiKey ?? process.env.BROADCAST_API_KEY ?? "").trim();
    if (!key) throw new AuthenticationError("API key is required", 401);
    this.apiKey = key;
    this.baseUrl = validateBaseUrl(cfg.baseUrl ?? "https://broadcast.blackt.uk");
    this.timeoutMs = cfg.timeoutMs ?? 30000;
    this.maxGetRetries = Math.max(0, cfg.maxGetRetries ?? 2);
    this.lang = cfg.lang;
  }

  toJSON(): Record<string, string> {
    return { baseUrl: this.baseUrl, apiKey: "[REDACTED]" };
  }

  [Symbol.for("nodejs.util.inspect.custom")](): string {
    return `BroadcastClient { baseUrl: '${this.baseUrl}', apiKey: '[REDACTED]' }`;
  }

  public readonly broadcast = {
    send: (p: BroadcastPayload) => this.req<BroadcastResponse>("POST", "/api/broadcast", { process: "run", ...p }),
    getStatus: (botId: string, lang = "en") => this.req<StatusResponse>("GET", `/api/status/${encodeURIComponent(botId)}?lang=${encodeURIComponent(lang)}`),
    stop: (botId: string) => this.req<BroadcastResponse>("POST", "/api/stop", { bot_id: botId }),
  };
  public readonly bots = { list: () => this.req<{ status: number; bots: Record<string, unknown>[] }>("GET", "/api/bots") };
  public readonly campaigns = {
    list: () => this.req<{ status: number; campaigns: Record<string, unknown>[] }>("GET", "/api/campaigns"),
    get: (id: string) => this.req<{ status: number; campaign: Record<string, unknown> }>("GET", `/api/campaigns/${encodeURIComponent(id)}`),
  };
  public readonly integrations = {
    configureCleanup: (enabled: boolean, callbackUrl = "", secret = "") =>
      this.req<{ status: number; enabled: boolean }>("PUT", "/api/integrations/cleanup", { enabled, callback_url: callbackUrl, secret }),
  };

  health() { return this.req<{ status: string; version: string }>("GET", "/health", undefined, false); }
  getTypes() { return this.req<{ types: Record<string, unknown>[] }>("GET", "/api/types", undefined, false); }
  getLanguages() { return this.req<{ languages: Record<string, unknown>[] }>("GET", "/api/languages", undefined, false); }

  private async req<T>(method: string, path: string, body?: unknown, auth = true): Promise<T> {
    method = method.toUpperCase();
    // Non-idempotent operations (POST/PUT/PATCH/DELETE) are NEVER auto-retried.
    const canRetry = method === "GET";
    const attempts = canRetry ? 1 + this.maxGetRetries : 1;
    for (let i = 0; i < attempts; i++) {
      const headers: Record<string, string> = { Accept: "application/json", "User-Agent": SDK_USER_AGENT };
      if (this.lang) headers["X-Lang"] = this.lang;
      if (auth) headers["X-API-Key"] = this.apiKey;
      if (body !== undefined) headers["Content-Type"] = "application/json";
      let res: Response;
      try {
        res = await fetch(this.baseUrl + path, {
          method,
          headers,
          body: body !== undefined ? JSON.stringify(body) : undefined,
          signal: AbortSignal.timeout(this.timeoutMs),
          redirect: "error",
        });
      } catch (err) {
        const msg = err instanceof Error ? err.message : "Network error";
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
      let data: Record<string, unknown> = {};
      if (raw.trim()) {
        try {
          data = JSON.parse(raw) as Record<string, unknown>;
        } catch {
          if (res.ok) throw new BroadcastError("Malformed JSON response from server", res.status);
          data = { raw: raw.slice(0, 256) };
        }
      }
      if (res.ok) return data as T;
      const raHeader = res.headers.get("retry-after");
      const ra = raHeader && /^\d+$/.test(raHeader) ? Number(raHeader) : null;
      if (canRetry && (res.status === 429 || res.status >= 500) && i + 1 < attempts) {
        const delay = Math.min((ra ? ra * 200 : 200 * (2 ** i)) + Math.floor(Math.random() * 80), 5000);
        await new Promise((r) => setTimeout(r, delay));
        continue;
      }
      const msg = String(data.message ?? `HTTP ${res.status}`);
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
