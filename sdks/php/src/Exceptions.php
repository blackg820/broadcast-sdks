<?php
declare(strict_types=1);
namespace BroadcastSdk;
class BroadcastException extends \RuntimeException {
    public function __construct(string $message, public readonly int $statusCode = 0, public readonly array $payload = []) { parent::__construct($message, $statusCode); }
}
class AuthenticationException extends BroadcastException {}
class AuthorizationException extends BroadcastException {}
class ValidationException extends BroadcastException {}
class NotFoundException extends BroadcastException {}
class ConflictException extends BroadcastException {}
class RateLimitException extends BroadcastException {
    public function __construct(string $message, public readonly ?int $retryAfter = null, array $payload = []) { parent::__construct($message, 429, $payload); }
}
class ServerException extends BroadcastException {}
class NetworkException extends BroadcastException {}
