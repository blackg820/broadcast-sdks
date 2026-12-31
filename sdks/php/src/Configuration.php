<?php
declare(strict_types=1);
namespace BroadcastSdk;

final class Configuration {
    public readonly string $baseUrl;
    public readonly string $apiKey;

    public function __construct(
        ?string $apiKey = null,
        string $baseUrl = 'https://broadcast.blackt.uk',
        public readonly int $timeoutSeconds = 30,
        public readonly int $connectTimeoutSeconds = 10,
        public readonly int $maxGetRetries = 2,
        public readonly bool $verifyTls = true,
        public readonly ?string $lang = null,
    ) {
        $k = trim((string)($apiKey ?? getenv('BROADCAST_API_KEY') ?: ''));
        if ($k === '') {
            throw new AuthenticationException('API key is required.', 401);
        }
        $cleanedUrl = rtrim(trim($baseUrl), '/');
        $parts = parse_url($cleanedUrl);
        if (!is_array($parts) || empty($parts['scheme']) || empty($parts['host'])) {
            throw new ValidationException('baseUrl must be a valid https:// URL.', 400);
        }
        $scheme = strtolower($parts['scheme']);
        $host = strtolower(trim($parts['host'], '[]'));
        if ($scheme !== 'https' && $scheme !== 'http') {
            throw new ValidationException('baseUrl must use https:// (or http:// for localhost only).', 400);
        }
        if (isset($parts['user']) || isset($parts['pass'])) {
            throw new ValidationException('baseUrl must not contain embedded credentials.', 400);
        }
        if ($scheme === 'http' && !in_array($host, ['127.0.0.1', 'localhost', '::1'], true)) {
            throw new ValidationException('HTTPS is required for non-localhost baseUrl.', 400);
        }
        $this->apiKey = $k;
        $this->baseUrl = $cleanedUrl;
    }

    public function __debugInfo(): array {
        return ['baseUrl' => $this->baseUrl, 'apiKey' => '[REDACTED]'];
    }
}
