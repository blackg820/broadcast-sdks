<?php
declare(strict_types=1);
namespace BroadcastSdk;
final class WebhookVerifier {
    public static function verifyTelegramSecret(string $received, string $expected): bool {
        return $received !== '' && $expected !== '' && hash_equals(hash('sha256', $expected), hash('sha256', $received));
    }
    public static function verifyCleanupSignature(string $rawBody, string $ts, string $sig, string $secret, int $skew = 300, ?int $now = null): bool {
        if ($secret === '' || !ctype_digit($ts) || !str_starts_with($sig, 'sha256=')) { return false; }
        if (abs(($now ?? time()) - (int)$ts) > $skew) { return false; }
        return hash_equals('sha256=' . hash_hmac('sha256', $ts . '.' . $rawBody, $secret), strtolower($sig));
    }
}
