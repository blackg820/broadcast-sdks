package uk.blackt.broadcast;

import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.time.Duration;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.ThreadLocalRandom;

public final class BroadcastClient {
    public static final String SDK_USER_AGENT = "broadcast-sdk-java/3.0.0";
    private static final Set<String> LOOPBACK = Set.of("127.0.0.1", "localhost", "::1", "[::1]");

    public static class ApiException extends RuntimeException {
        public final int statusCode;
        public final Integer retryAfter;
        public ApiException(int code, String msg) { this(code, msg, null); }
        public ApiException(int code, String msg, Integer retryAfter) {
            super(msg);
            this.statusCode = code;
            this.retryAfter = retryAfter;
        }
    }
    public static class AuthenticationException extends ApiException { public AuthenticationException(String msg) { super(401, msg); } }
    public static class AuthorizationException extends ApiException { public AuthorizationException(String msg) { super(403, msg); } }
    public static class ValidationException extends ApiException { public ValidationException(int code, String msg) { super(code, msg); } }
    public static class NotFoundException extends ApiException { public NotFoundException(String msg) { super(404, msg); } }
    public static class RateLimitException extends ApiException { public RateLimitException(String msg, Integer retryAfter) { super(429, msg, retryAfter); } }
    public static class ServerException extends ApiException { public ServerException(int code, String msg) { super(code, msg); } }

    private final String baseUrl;
    private final String apiKey;
    private final int maxGetRetries;
    private final Duration timeout;
    private final HttpClient http;

    public BroadcastClient(String apiKey, String baseUrl) {
        this(apiKey, baseUrl, Duration.ofSeconds(30), 2);
    }

    public BroadcastClient(String apiKey, String baseUrl, Duration timeout, int maxGetRetries) {
        if (apiKey == null || apiKey.isBlank()) throw new IllegalArgumentException("API key required");
        this.apiKey = apiKey.trim();
        this.baseUrl = validateBaseUrl(baseUrl);
        this.timeout = timeout != null ? timeout : Duration.ofSeconds(30);
        this.maxGetRetries = Math.max(0, maxGetRetries);
        this.http = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(10))
            .followRedirects(HttpClient.Redirect.NEVER)
            .build();
    }

    private static String validateBaseUrl(String raw) {
        String cleaned = raw == null ? "" : raw.trim().replaceAll("/+$", "");
        URI uri = URI.create(cleaned);
        String scheme = uri.getScheme() == null ? "" : uri.getScheme().toLowerCase(Locale.ROOT);
        String host = uri.getHost() == null ? "" : uri.getHost().toLowerCase(Locale.ROOT);
        if ((!scheme.equals("https") && !scheme.equals("http")) || host.isEmpty()) {
            throw new IllegalArgumentException("baseUrl must be a valid https:// URL");
        }
        if (uri.getUserInfo() != null) {
            throw new IllegalArgumentException("baseUrl must not contain embedded credentials");
        }
        if (scheme.equals("http") && !LOOPBACK.contains(host)) {
            throw new IllegalArgumentException("HTTPS is required for non-localhost baseUrl");
        }
        return cleaned;
    }

    @Override
    public String toString() {
        return "BroadcastClient{baseUrl='" + baseUrl + "', apiKey='[REDACTED]'}";
    }

    public String request(String method, String path, String jsonBody, boolean auth) throws Exception {
        String m = method.toUpperCase(Locale.ROOT);
        boolean canRetry = "GET".equals(m);
        int attempts = canRetry ? (1 + maxGetRetries) : 1;

        for (int i = 0; i < attempts; i++) {
            HttpRequest.Builder b = HttpRequest.newBuilder(URI.create(baseUrl + path))
                .timeout(timeout)
                .header("Accept", "application/json")
                .header("User-Agent", SDK_USER_AGENT);
            if (auth) b.header("X-API-Key", apiKey);
            if (jsonBody != null) {
                b.header("Content-Type", "application/json").method(m, HttpRequest.BodyPublishers.ofString(jsonBody));
            } else {
                b.method(m, HttpRequest.BodyPublishers.noBody());
            }
            HttpResponse<String> r = http.send(b.build(), HttpResponse.BodyHandlers.ofString());
            int code = r.statusCode();
            if (code >= 300 && code < 400) {
                throw new ApiException(code, "Unexpected redirect HTTP " + code + "; redirects are disabled");
            }
            if (code >= 200 && code < 300) {
                return r.body();
            }
            Integer ra = r.headers().firstValue("retry-after")
                .filter(s -> s.matches("\\d+"))
                .map(Integer::parseInt)
                .orElse(null);
            if (canRetry && (code == 429 || code >= 500) && i + 1 < attempts) {
                long delayMs = ra != null ? Math.min(ra * 200L, 5000L) : Math.min((200L << i) + ThreadLocalRandom.current().nextInt(80), 5000L);
                Thread.sleep(delayMs);
                continue;
            }
            if (code == 401) throw new AuthenticationException("HTTP 401");
            if (code == 403) throw new AuthorizationException("HTTP 403");
            if (code == 400 || code == 422) throw new ValidationException(code, "HTTP " + code);
            if (code == 404) throw new NotFoundException("HTTP 404");
            if (code == 429) throw new RateLimitException("HTTP 429", ra);
            if (code >= 500) throw new ServerException(code, "HTTP " + code);
            throw new ApiException(code, "HTTP " + code);
        }
        throw new ApiException(0, "Request failed");
    }

    private static String escapeJson(String s) {
        return s.replace("\\", "\\\\").replace("\"", "\\\"");
    }

    public String health() throws Exception { return request("GET", "/health", null, false); }
    public String getTypes() throws Exception { return request("GET", "/api/types", null, false); }
    public String getLanguages() throws Exception { return request("GET", "/api/languages", null, false); }
    public String sendBroadcast(String jsonPayload) throws Exception { return request("POST", "/api/broadcast", jsonPayload, true); }
    public String listBots() throws Exception { return request("GET", "/api/bots", null, true); }
    public String getStatus(String botId) throws Exception { return request("GET", "/api/status/" + URLEncoder.encode(botId, StandardCharsets.UTF_8), null, true); }
    public String stop(String botId) throws Exception { return request("POST", "/api/stop", "{\"bot_id\":\"" + escapeJson(botId) + "\"}", true); }
    public String listCampaigns() throws Exception { return request("GET", "/api/campaigns", null, true); }
    public String getCampaign(String id) throws Exception { return request("GET", "/api/campaigns/" + URLEncoder.encode(id, StandardCharsets.UTF_8), null, true); }
    public String configureCleanup(boolean enabled, String callbackUrl, String secret) throws Exception {
        String body = "{\"enabled\":" + enabled + ",\"callback_url\":\"" + escapeJson(callbackUrl) + "\",\"secret\":\"" + escapeJson(secret) + "\"}";
        return request("PUT", "/api/integrations/cleanup", body, true);
    }

    public static boolean verifyWebhookSecret(String received, String expected) throws Exception {
        if (received == null || expected == null || received.isEmpty() || expected.isEmpty()) return false;
        MessageDigest md = MessageDigest.getInstance("SHA-256");
        return MessageDigest.isEqual(md.digest(received.getBytes(StandardCharsets.UTF_8)), md.digest(expected.getBytes(StandardCharsets.UTF_8)));
    }
}
