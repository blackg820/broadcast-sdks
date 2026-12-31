class BroadcastError(Exception):
    def __init__(self, message: str, status_code: int = 0, payload: dict | None = None):
        super().__init__(message); self.status_code = status_code; self.payload = payload or {}
class AuthenticationError(BroadcastError): pass
class AuthorizationError(BroadcastError): pass
class ValidationError(BroadcastError): pass
class NotFoundError(BroadcastError): pass
class ConflictError(BroadcastError): pass
class RateLimitError(BroadcastError):
    def __init__(self, message: str, retry_after: int | None = None, payload: dict | None = None):
        super().__init__(message, 429, payload); self.retry_after = retry_after
class ServerError(BroadcastError): pass
class NetworkError(BroadcastError): pass
