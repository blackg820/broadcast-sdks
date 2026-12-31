import 'dart:convert';
import 'dart:io';
import 'dart:math';

const String sdkUserAgent = 'broadcast-sdk-dart/3.0.0';
const Set<String> _loopbackHosts = {'127.0.0.1', 'localhost', '::1'};

class BroadcastApiException implements Exception {
  final int statusCode;
  final String message;
  final int? retryAfter;
  BroadcastApiException(this.statusCode, this.message, {this.retryAfter});
  @override
  String toString() => 'BroadcastApiException($statusCode): $message';
}

class BroadcastClient {
  final String _apiKey;
  final String baseUrl;
  final Duration timeout;
  final int maxGetRetries;

  BroadcastClient({
    required String apiKey,
    String baseUrl = 'https://broadcast.blackt.uk',
    this.timeout = const Duration(seconds: 30),
    this.maxGetRetries = 2,
  })  : _apiKey = apiKey.trim(),
        baseUrl = _validateBaseUrl(baseUrl) {
    if (_apiKey.isEmpty) throw BroadcastApiException(401, 'API key required');
  }

  static String _validateBaseUrl(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(cleaned);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http') || uri.host.isEmpty) {
      throw BroadcastApiException(400, 'baseUrl must be a valid https:// URL');
    }
    if (uri.userInfo.isNotEmpty) {
      throw BroadcastApiException(400, 'baseUrl must not contain embedded credentials');
    }
    if (uri.scheme == 'http' && !_loopbackHosts.contains(uri.host.toLowerCase())) {
      throw BroadcastApiException(400, 'HTTPS is required for non-localhost baseUrl');
    }
    return cleaned;
  }

  @override
  String toString() => 'BroadcastClient(baseUrl: $baseUrl, apiKey: [REDACTED])';

  Future<Map<String, dynamic>> request(String method, String path, {Map<String, dynamic>? body, bool auth = true}) async {
    final m = method.toUpperCase();
    final canRetry = m == 'GET';
    final attempts = canRetry ? (1 + (maxGetRetries < 0 ? 0 : maxGetRetries)) : 1;
    final rng = Random();

    for (var i = 0; i < attempts; i++) {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      try {
        final req = await client.openUrl(m, Uri.parse('$baseUrl$path')).timeout(timeout);
        req.followRedirects = false;
        req.headers.set('Accept', 'application/json');
        req.headers.set('User-Agent', sdkUserAgent);
        if (auth) req.headers.set('X-API-Key', _apiKey);
        if (body != null) {
          final bytes = utf8.encode(jsonEncode(body));
          req.headers.contentType = ContentType.json;
          req.contentLength = bytes.length;
          req.add(bytes);
        }
        final res = await req.close().timeout(timeout);
        final code = res.statusCode;
        if (code >= 300 && code < 400) {
          throw BroadcastApiException(code, 'Unexpected redirect HTTP $code; redirects are disabled');
        }
        final raw = await res.transform(utf8.decoder).join();
        Map<String, dynamic> data = <String, dynamic>{};
        if (raw.trim().isNotEmpty) {
          try {
            final decoded = jsonDecode(raw);
            if (decoded is Map<String, dynamic>) data = decoded;
          } catch (_) {
            if (code >= 200 && code < 300) {
              throw BroadcastApiException(code, 'Malformed JSON response from server');
            }
          }
        }
        if (code >= 200 && code < 300) return data;
        final raStr = res.headers.value('retry-after');
        final ra = raStr != null ? int.tryParse(raStr) : null;
        if (canRetry && (code == 429 || code >= 500) && i + 1 < attempts) {
          final delayMs = ra != null ? min(ra * 200, 5000) : min((200 << i) + rng.nextInt(80), 5000);
          await Future.delayed(Duration(milliseconds: delayMs));
          continue;
        }
        throw BroadcastApiException(code, '${data['message'] ?? 'HTTP $code'}', retryAfter: ra);
      } finally {
        client.close();
      }
    }
    throw BroadcastApiException(0, 'Request failed');
  }

  Future<Map<String, dynamic>> health() => request('GET', '/health', auth: false);
  Future<Map<String, dynamic>> getTypes() => request('GET', '/api/types', auth: false);
  Future<Map<String, dynamic>> getLanguages() => request('GET', '/api/languages', auth: false);
  Future<Map<String, dynamic>> sendBroadcast(Map<String, dynamic> p) => request('POST', '/api/broadcast', body: {'process': 'run', ...p});
  Future<Map<String, dynamic>> listBots() => request('GET', '/api/bots');
  Future<Map<String, dynamic>> getStatus(String botId) => request('GET', '/api/status/${Uri.encodeComponent(botId)}');
  Future<Map<String, dynamic>> stop(String botId) => request('POST', '/api/stop', body: {'bot_id': botId});
  Future<Map<String, dynamic>> listCampaigns() => request('GET', '/api/campaigns');
  Future<Map<String, dynamic>> getCampaign(String id) => request('GET', '/api/campaigns/${Uri.encodeComponent(id)}');
  Future<Map<String, dynamic>> configureCleanup(bool enabled, {String url = '', String secret = ''}) =>
      request('PUT', '/api/integrations/cleanup', body: {'enabled': enabled, 'callback_url': url, 'secret': secret});

  static bool verifyWebhookSecret(String received, String expected) {
    if (received.isEmpty || expected.isEmpty || received.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < received.length; i++) {
      diff |= received.codeUnitAt(i) ^ expected.codeUnitAt(i);
    }
    return diff == 0;
  }
}
