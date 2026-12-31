import hashlib, hmac, time
class WebhookVerifier:
    @staticmethod
    def verify_telegram_secret(received: str, expected: str) -> bool:
        if not received or not expected: return False
        return hmac.compare_digest(hashlib.sha256(received.encode()).hexdigest(), hashlib.sha256(expected.encode()).hexdigest())
    @staticmethod
    def verify_cleanup_signature(raw_body: bytes, timestamp: str, signature: str, secret: str, max_skew: int = 300, now: int | None = None) -> bool:
        if not secret or not timestamp.isdigit() or not signature.startswith("sha256="): return False
        if abs((int(time.time()) if now is None else now) - int(timestamp)) > max_skew: return False
        mac = hmac.new(secret.encode(), timestamp.encode() + b"." + raw_body, hashlib.sha256).hexdigest()
        return hmac.compare_digest("sha256=" + mac, signature.lower())
