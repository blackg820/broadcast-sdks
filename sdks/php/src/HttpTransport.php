<?php
declare(strict_types=1);
namespace BroadcastSdk;

final class HttpTransport {
    private const USER_AGENT = 'broadcast-sdk-php/3.0.0';

    public function __construct(private readonly Configuration $config) {}

    public function request(string $method, string $path, ?array $body = null, bool $auth = true): array {
        $method = strtoupper($method);
        // Non-idempotent methods (POST/PUT/PATCH/DELETE) are NEVER auto-retried.
        $canRetry = ($method === 'GET');
        $attempts = $canRetry ? (1 + max(0, $this->config->maxGetRetries)) : 1;
        for ($i = 0; $i < $attempts; $i++) {
            $ch = curl_init($this->config->baseUrl . $path);
            $headers = ['Accept: application/json', 'User-Agent: ' . self::USER_AGENT];
            if ($this->config->lang !== null && $this->config->lang !== '') {
                $headers[] = 'X-Lang: ' . $this->config->lang;
            }
            if ($auth) {
                $headers[] = 'X-API-Key: ' . $this->config->apiKey;
            }
            if ($body !== null) {
                $headers[] = 'Content-Type: application/json';
            }
            $respHeaders = [];
            curl_setopt_array($ch, [
                CURLOPT_CUSTOMREQUEST => $method,
                CURLOPT_RETURNTRANSFER => true,
                CURLOPT_HTTPHEADER => $headers,
                CURLOPT_TIMEOUT => $this->config->timeoutSeconds,
                CURLOPT_CONNECTTIMEOUT => $this->config->connectTimeoutSeconds,
                CURLOPT_SSL_VERIFYPEER => $this->config->verifyTls,
                CURLOPT_SSL_VERIFYHOST => $this->config->verifyTls ? 2 : 0,
                CURLOPT_FOLLOWLOCATION => false,
                CURLOPT_HEADERFUNCTION => static function ($c, string $h) use (&$respHeaders): int {
                    $p = explode(':', $h, 2);
                    if (count($p) === 2) {
                        $respHeaders[strtolower(trim($p[0]))] = trim($p[1]);
                    }
                    return strlen($h);
                },
            ]);
            if ($body !== null) {
                curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode($body, JSON_THROW_ON_ERROR));
            }
            $raw = curl_exec($ch);
            $errno = curl_errno($ch);
            $err = curl_error($ch);
            $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
            curl_close($ch);

            if ($errno !== 0 || $raw === false) {
                if ($canRetry && $i + 1 < $attempts) {
                    usleep((int)(200000 * (2 ** $i)) + random_int(0, 80000));
                    continue;
                }
                throw new NetworkException('HTTP error [' . $errno . ']: ' . $err, 0);
            }
            if ($code >= 300 && $code < 400) {
                throw new BroadcastException('Unexpected redirect HTTP ' . $code . '; redirects are disabled to prevent credential leakage.', $code);
            }
            $trimmedRaw = trim((string)$raw);
            $decoded = $trimmedRaw === '' ? [] : json_decode($trimmedRaw, true);
            if ($code >= 200 && $code < 300) {
                if ($trimmedRaw !== '' && !is_array($decoded)) {
                    throw new BroadcastException('Malformed JSON response from server.', $code);
                }
                return is_array($decoded) ? $decoded : [];
            }
            $data = is_array($decoded) ? $decoded : ['raw' => substr((string)$raw, 0, 256)];
            $msg = (string)($data['message'] ?? ('HTTP ' . $code));
            $ra = isset($respHeaders['retry-after']) && ctype_digit($respHeaders['retry-after']) ? (int)$respHeaders['retry-after'] : null;
            if ($canRetry && ($code === 429 || $code >= 500) && $i + 1 < $attempts) {
                $baseUs = $ra !== null ? min($ra, 5) * 200000 : (int)(200000 * (2 ** $i));
                usleep(min($baseUs + random_int(0, 80000), 5000000));
                continue;
            }
            match (true) {
                $code === 401 => throw new AuthenticationException($msg, $code, $data),
                $code === 403 => throw new AuthorizationException($msg, $code, $data),
                $code === 400 || $code === 422 => throw new ValidationException($msg, $code, $data),
                $code === 404 => throw new NotFoundException($msg, $code, $data),
                $code === 409 => throw new ConflictException($msg, $code, $data),
                $code === 429 => throw new RateLimitException($msg, $ra, $data),
                $code >= 500  => throw new ServerException($msg, $code, $data),
                default       => throw new BroadcastException($msg, $code, $data),
            };
        }
        throw new NetworkException('Request failed after retries.');
    }
}
