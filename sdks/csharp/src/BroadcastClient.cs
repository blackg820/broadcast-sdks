using System;
using System.Collections.Generic;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace BroadcastSdk;

public class BroadcastApiException : Exception
{
    public int StatusCode { get; }
    public int? RetryAfter { get; }
    public BroadcastApiException(int code, string msg, int? retryAfter = null) : base(msg)
    {
        StatusCode = code;
        RetryAfter = retryAfter;
    }
}

public sealed class BroadcastClient : IDisposable
{
    public const string SdkUserAgent = "broadcast-sdk-csharp/3.0.0";
    private static readonly HashSet<string> LoopbackHosts = new(StringComparer.OrdinalIgnoreCase) { "127.0.0.1", "localhost", "::1" };

    private readonly string _apiKey;
    private readonly string _baseUrl;
    private readonly int _maxGetRetries;
    private readonly HttpClient _http;

    public BroadcastClient(string apiKey, string baseUrl = "https://broadcast.blackt.uk", TimeSpan? timeout = null, int maxGetRetries = 2)
    {
        if (string.IsNullOrWhiteSpace(apiKey)) throw new ArgumentException("API key required", nameof(apiKey));
        _apiKey = apiKey.Trim();
        _baseUrl = ValidateBaseUrl(baseUrl);
        _maxGetRetries = Math.Max(0, maxGetRetries);
        _http = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false })
        {
            Timeout = timeout ?? TimeSpan.FromSeconds(30)
        };
    }

    private static string ValidateBaseUrl(string raw)
    {
        var cleaned = (raw ?? string.Empty).Trim().TrimEnd('/');
        if (!Uri.TryCreate(cleaned, UriKind.Absolute, out var uri) ||
            (uri.Scheme != Uri.UriSchemeHttps && uri.Scheme != Uri.UriSchemeHttp) ||
            string.IsNullOrWhiteSpace(uri.Host))
        {
            throw new ArgumentException("baseUrl must be a valid https:// URL", nameof(baseUrl));
        }
        if (!string.IsNullOrEmpty(uri.UserInfo))
        {
            throw new ArgumentException("baseUrl must not contain embedded credentials", nameof(baseUrl));
        }
        if (uri.Scheme == Uri.UriSchemeHttp && !LoopbackHosts.Contains(uri.Host.Trim('[', ']')))
        {
            throw new ArgumentException("HTTPS is required for non-localhost baseUrl", nameof(baseUrl));
        }
        return cleaned;
    }

    public override string ToString() => $"BroadcastClient(BaseUrl={_baseUrl}, ApiKey=[REDACTED])";

    public async Task<string> RequestAsync(HttpMethod method, string path, object? body = null, bool auth = true, CancellationToken ct = default)
    {
        bool canRetry = method == HttpMethod.Get;
        int attempts = canRetry ? (1 + _maxGetRetries) : 1;

        for (int i = 0; i < attempts; i++)
        {
            using var req = new HttpRequestMessage(method, _baseUrl + path);
            req.Headers.Add("Accept", "application/json");
            req.Headers.Add("User-Agent", SdkUserAgent);
            if (auth) req.Headers.Add("X-API-Key", _apiKey);
            if (body != null) req.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");

            using var res = await _http.SendAsync(req, ct).ConfigureAwait(false);
            int code = (int)res.StatusCode;
            if (code >= 300 && code < 400)
            {
                throw new BroadcastApiException(code, $"Unexpected redirect HTTP {code}; redirects are disabled");
            }
            var raw = await res.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            if (res.IsSuccessStatusCode) return raw;

            int? ra = res.Headers.RetryAfter?.Delta is TimeSpan delta ? (int)delta.TotalSeconds : null;
            if (canRetry && (code == 429 || code >= 500) && i + 1 < attempts)
            {
                int delayMs = ra.HasValue ? Math.Min(ra.Value * 200, 5000) : Math.Min((200 << i) + Random.Shared.Next(80), 5000);
                await Task.Delay(delayMs, ct).ConfigureAwait(false);
                continue;
            }
            throw new BroadcastApiException(code, $"HTTP {code}", ra);
        }
        throw new BroadcastApiException(0, "Request failed");
    }

    public Task<string> HealthAsync(CancellationToken ct = default) => RequestAsync(HttpMethod.Get, "/health", null, false, ct);
    public Task<string> GetTypesAsync(CancellationToken ct = default) => RequestAsync(HttpMethod.Get, "/api/types", null, false, ct);
    public Task<string> GetLanguagesAsync(CancellationToken ct = default) => RequestAsync(HttpMethod.Get, "/api/languages", null, false, ct);
    public Task<string> SendBroadcastAsync(object payload, CancellationToken ct = default) => RequestAsync(HttpMethod.Post, "/api/broadcast", payload, true, ct);
    public Task<string> ListBotsAsync(CancellationToken ct = default) => RequestAsync(HttpMethod.Get, "/api/bots", null, true, ct);
    public Task<string> GetStatusAsync(string botId, CancellationToken ct = default) => RequestAsync(HttpMethod.Get, $"/api/status/{Uri.EscapeDataString(botId)}", null, true, ct);
    public Task<string> StopAsync(string botId, CancellationToken ct = default) => RequestAsync(HttpMethod.Post, "/api/stop", new { bot_id = botId }, true, ct);
    public Task<string> ListCampaignsAsync(CancellationToken ct = default) => RequestAsync(HttpMethod.Get, "/api/campaigns", null, true, ct);
    public Task<string> GetCampaignAsync(string id, CancellationToken ct = default) => RequestAsync(HttpMethod.Get, $"/api/campaigns/{Uri.EscapeDataString(id)}", null, true, ct);
    public Task<string> ConfigureCleanupAsync(bool enabled, string callbackUrl = "", string secret = "", CancellationToken ct = default) =>
        RequestAsync(HttpMethod.Put, "/api/integrations/cleanup", new { enabled, callback_url = callbackUrl, secret }, true, ct);

    public static bool VerifyWebhookSecret(string received, string expected)
    {
        if (string.IsNullOrEmpty(received) || string.IsNullOrEmpty(expected)) return false;
        return CryptographicOperations.FixedTimeEquals(
            SHA256.HashData(Encoding.UTF8.GetBytes(received)),
            SHA256.HashData(Encoding.UTF8.GetBytes(expected)));
    }

    public void Dispose() => _http.Dispose();
}
