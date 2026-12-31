import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

public enum BroadcastError: Error {
    case invalidConfiguration(String)
    case redirectBlocked(Int)
    case httpError(Int, Int?)
    case malformedResponse
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public final class BroadcastClient: CustomStringConvertible, @unchecked Sendable {
    public static let sdkUserAgent = "broadcast-sdk-swift/3.0.0"
    private static let loopbackHosts: Set<String> = ["127.0.0.1", "localhost", "::1"]

    private let apiKey: String
    private let baseURL: String
    private let timeout: TimeInterval
    private let maxGetRetries: Int
    private let session: URLSession

    public var description: String {
        "BroadcastClient(baseURL: \(baseURL), apiKey: [REDACTED])"
    }

    public init(apiKey: String, baseURL: String = "https://broadcast.blackt.uk", timeout: TimeInterval = 30, maxGetRetries: Int = 2) throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BroadcastError.invalidConfiguration("API key required")
        }
        let cleanedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let comps = URLComponents(string: cleanedURL),
              let scheme = comps.scheme?.lowercased(),
              let host = comps.host?.lowercased(),
              (scheme == "https" || scheme == "http"),
              !host.isEmpty else {
            throw BroadcastError.invalidConfiguration("baseURL must be a valid https:// URL")
        }
        if comps.user != nil || comps.password != nil {
            throw BroadcastError.invalidConfiguration("baseURL must not contain embedded credentials")
        }
        if scheme == "http" && !Self.loopbackHosts.contains(host) {
            throw BroadcastError.invalidConfiguration("HTTPS is required for non-localhost baseURL")
        }
        self.apiKey = trimmed
        self.baseURL = cleanedURL
        self.timeout = timeout
        self.maxGetRetries = max(0, maxGetRetries)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        self.session = URLSession(configuration: cfg, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }

    public func request(method: String, path: String, body: [String: Any]? = nil, auth: Bool = true) async throws -> Data {
        let m = method.uppercased()
        let canRetry = (m == "GET")
        let attempts = canRetry ? (1 + maxGetRetries) : 1
        guard let url = URL(string: baseURL + path) else {
            throw BroadcastError.invalidConfiguration("Invalid request URL")
        }

        for i in 0..<attempts {
            var req = URLRequest(url: url)
            req.httpMethod = m
            req.timeoutInterval = timeout
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue(Self.sdkUserAgent, forHTTPHeaderField: "User-Agent")
            if auth { req.setValue(apiKey, forHTTPHeaderField: "X-API-Key") }
            if let body = body {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            let (data, resp) = try await session.data(for: req)
            let httpResp = resp as? HTTPURLResponse
            let code = httpResp?.statusCode ?? 0
            if (300..<400).contains(code) {
                throw BroadcastError.redirectBlocked(code)
            }
            if (200..<300).contains(code) {
                return data
            }
            let ra = httpResp?.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) }
            if canRetry && (code == 429 || code >= 500) && i + 1 < attempts {
                let delayMs = ra.map { min($0 * 200, 5000) } ?? min(200 * (1 << i), 5000)
                try await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
                continue
            }
            throw BroadcastError.httpError(code, ra)
        }
        throw BroadcastError.httpError(0, nil)
    }

    private func encodeSegment(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }

    public func health() async throws -> Data { try await request(method: "GET", path: "/health", auth: false) }
    public func getTypes() async throws -> Data { try await request(method: "GET", path: "/api/types", auth: false) }
    public func getLanguages() async throws -> Data { try await request(method: "GET", path: "/api/languages", auth: false) }
    public func sendBroadcast(payload: [String: Any]) async throws -> Data { try await request(method: "POST", path: "/api/broadcast", body: payload) }
    public func listBots() async throws -> Data { try await request(method: "GET", path: "/api/bots") }
    public func getStatus(botId: String) async throws -> Data { try await request(method: "GET", path: "/api/status/\(encodeSegment(botId))") }
    public func stop(botId: String) async throws -> Data { try await request(method: "POST", path: "/api/stop", body: ["bot_id": botId]) }
    public func listCampaigns() async throws -> Data { try await request(method: "GET", path: "/api/campaigns") }
    public func getCampaign(id: String) async throws -> Data { try await request(method: "GET", path: "/api/campaigns/\(encodeSegment(id))") }
    public func configureCleanup(enabled: Bool, callbackUrl: String = "", secret: String = "") async throws -> Data {
        try await request(method: "PUT", path: "/api/integrations/cleanup", body: ["enabled": enabled, "callback_url": callbackUrl, "secret": secret])
    }

    public static func verifyWebhookSecret(received: String, expected: String) -> Bool {
        guard !received.isEmpty && !expected.isEmpty else { return false }
        #if canImport(CryptoKit)
        let a = Array(SHA256.hash(data: Data(received.utf8)))
        let b = Array(SHA256.hash(data: Data(expected.utf8)))
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
        #else
        let a = Array(received.utf8)
        let b = Array(expected.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
        #endif
    }
}
