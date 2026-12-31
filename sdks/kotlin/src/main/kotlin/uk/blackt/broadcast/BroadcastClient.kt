package uk.blackt.broadcast

import java.net.URI
import java.net.URLEncoder
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.time.Duration
import java.util.Locale
import java.util.concurrent.ThreadLocalRandom

class BroadcastApiException(val statusCode: Int, message: String, val retryAfter: Int? = null) : RuntimeException(message)

class BroadcastClient(
    private val apiKey: String,
    baseUrl: String = "https://broadcast.blackt.uk",
    private val timeout: Duration = Duration.ofSeconds(30),
    private val maxGetRetries: Int = 2
) {
    private val baseUrl: String
    private val http: HttpClient = HttpClient.newBuilder()
        .connectTimeout(Duration.ofSeconds(10))
        .followRedirects(HttpClient.Redirect.NEVER)
        .build()

    init {
        require(apiKey.isNotBlank()) { "API key required" }
        this.baseUrl = validateBaseUrl(baseUrl)
    }

    override fun toString(): String = "BroadcastClient(baseUrl='$baseUrl', apiKey='[REDACTED]')"

    fun request(method: String, path: String, jsonBody: String? = null, auth: Boolean = true): String {
        val m = method.toUpperCase(Locale.ROOT)
        val canRetry = m == "GET"
        val attempts = if (canRetry) 1 + maxOf(0, maxGetRetries) else 1

        for (i in 0 until attempts) {
            val b = HttpRequest.newBuilder(URI.create(baseUrl + path))
                .timeout(timeout)
                .header("Accept", "application/json")
                .header("User-Agent", SDK_USER_AGENT)
            if (auth) b.header("X-API-Key", apiKey.trim())
            if (jsonBody != null) {
                b.header("Content-Type", "application/json").method(m, HttpRequest.BodyPublishers.ofString(jsonBody))
            } else {
                b.method(m, HttpRequest.BodyPublishers.noBody())
            }
            val r = http.send(b.build(), HttpResponse.BodyHandlers.ofString())
            val code = r.statusCode()
            if (code in 300..399) {
                throw BroadcastApiException(code, "Unexpected redirect HTTP $code; redirects are disabled")
            }
            if (code in 200..299) return r.body()
            val ra = r.headers().firstValue("retry-after").orElse(null)?.toIntOrNull()
            if (canRetry && (code == 429 || code >= 500) && i + 1 < attempts) {
                val delayMs = if (ra != null) minOf(ra * 200L, 5000L) else minOf((200L shl i) + ThreadLocalRandom.current().nextInt(80), 5000L)
                Thread.sleep(delayMs)
                continue
            }
            throw BroadcastApiException(code, "HTTP $code", ra)
        }
        throw BroadcastApiException(0, "Request failed")
    }

    fun health() = request("GET", "/health", null, false)
    fun getTypes() = request("GET", "/api/types", null, false)
    fun getLanguages() = request("GET", "/api/languages", null, false)
    fun sendBroadcast(jsonPayload: String) = request("POST", "/api/broadcast", jsonPayload)
    fun listBots() = request("GET", "/api/bots")
    fun getStatus(botId: String) = request("GET", "/api/status/${URLEncoder.encode(botId, StandardCharsets.UTF_8)}")
    fun stop(botId: String) = request("POST", "/api/stop", "{\"bot_id\":\"${escapeJson(botId)}\"}")
    fun listCampaigns() = request("GET", "/api/campaigns")
    fun getCampaign(id: String) = request("GET", "/api/campaigns/${URLEncoder.encode(id, StandardCharsets.UTF_8)}")
    fun configureCleanup(enabled: Boolean, callbackUrl: String = "", secret: String = "") =
        request("PUT", "/api/integrations/cleanup", "{\"enabled\":$enabled,\"callback_url\":\"${escapeJson(callbackUrl)}\",\"secret\":\"${escapeJson(secret)}\"}")

    companion object {
        const val SDK_USER_AGENT = "broadcast-sdk-kotlin/3.0.0"
        private val LOOPBACK = setOf("127.0.0.1", "localhost", "::1", "[::1]")

        private fun escapeJson(s: String): String = s.replace("\\", "\\\\").replace("\"", "\\\"")

        private fun validateBaseUrl(raw: String): String {
            val cleaned = raw.trim().trimEnd('/')
            val uri = URI.create(cleaned)
            val scheme = uri.scheme?.toLowerCase(Locale.ROOT) ?: ""
            val host = uri.host?.toLowerCase(Locale.ROOT) ?: ""
            require((scheme == "https" || scheme == "http") && host.isNotEmpty()) { "baseUrl must be a valid https:// URL" }
            require(uri.userInfo == null) { "baseUrl must not contain embedded credentials" }
            require(scheme == "https" || host in LOOPBACK) { "HTTPS is required for non-localhost baseUrl" }
            return cleaned
        }

        fun verifyWebhookSecret(received: String, expected: String): Boolean {
            if (received.isEmpty() || expected.isEmpty()) return false
            val md = MessageDigest.getInstance("SHA-256")
            return MessageDigest.isEqual(md.digest(received.toByteArray()), md.digest(expected.toByteArray()))
        }
    }
}
