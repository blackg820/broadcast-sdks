# Broadcast SaaS — Official 12-Language SDKs (v3.0.0)

Official client libraries, OpenAPI 3.0.3 specification, Postman Collection, downloadable release archives, and 12-language conformance test suite for **Broadcast SaaS** (`https://broadcast.blackt.uk`).

## Official Stable SDKs (9)
- **PHP** (`sdks/php`)
- **Python** (`sdks/python`)
- **Go** (`sdks/go`)
- **JavaScript** (`sdks/javascript`)
- **TypeScript** (`sdks/typescript`)
- **Ruby** (`sdks/ruby`)
- **Java** (`sdks/java`)
- **C#** (`sdks/csharp`)
- **Dart** (`sdks/dart`)

## Preview SDKs (3)
- **Rust** (`sdks/rust`) — *Preview*
- **Kotlin** (`sdks/kotlin`) — *Preview*
- **Swift** (`sdks/swift`) — *Preview*

## Security & Multi-Tenant Guarantees
- Strict HTTPS enforcement for non-localhost base URLs (rejects embedded URL credentials and non-HTTP/HTTPS schemes).
- Redirects disabled across all 12 SDKs to prevent cross-origin `X-API-Key` leakage.
- Bounded exponential backoff with jitter + `Retry-After` strictly on `GET` requests (`POST`/`PUT` are never auto-retried).
- Redacted client debug/string representations (`[REDACTED]`).
- Constant-time webhook secret verification (`X-Telegram-Bot-Api-Secret-Token`).

## Shared Resources
- OpenAPI 3.0.3: `docs/openapi/openapi.yaml` & `docs/openapi/openapi.json`
- Postman Collection v2.1: `docs/postman/broadcast-saas.postman_collection.json`
- Release Archives & Checksums: `docs/downloads/SHA256SUMS.txt`
