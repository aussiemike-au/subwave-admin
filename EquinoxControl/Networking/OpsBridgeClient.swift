import Foundation

// The Equinox ops bridge on Docker1 (spec §6, source in ops-bridge/). LAN-only,
// bearer-token auth. Ten bad tokens lock this phone's IP out for 15 minutes,
// so a 401 is never retried.

nonisolated struct BridgeContainer: Codable, Sendable, Hashable, Identifiable {
    var name: String
    /// `running`, `exited`, `restarting`, `missing`, …
    var state: String?
    var running: Bool?
    /// `healthy | unhealthy | starting`, or nil without a healthcheck.
    var health: String?
    var startedAt: Timestamp?
    var uptimeSeconds: Double?
    var restartCount: Int?
    var image: String?
    var error: String?

    var id: String { name }
}

nonisolated struct BridgeContainersResponse: Codable, Sendable {
    var containers: [BridgeContainer]?
    /// The station's /health as the bridge sees it: `on-air`, `starting` or `down`.
    var station: String?
}

nonisolated struct BridgeRestartResult: Codable, Sendable, Hashable {
    var name: String?
    var ok: Bool?
    var waitedMs: Double?
    var container: BridgeContainer?
    var station: String?
    var error: String?
}

nonisolated struct BridgeStackResult: Codable, Sendable {
    var ok: Bool?
    var steps: [BridgeRestartResult]?
}

nonisolated struct RunPodHealth: Codable, Sendable {
    var ok: Bool?
    var endpointId: String?
    var jobs: Jobs?
    var workers: Workers?
    var error: String?
    var checkedAt: Timestamp?

    nonisolated struct Jobs: Codable, Sendable {
        var completed: Int?
        var failed: Int?
        var inProgress: Int?
        var inQueue: Int?
        var retried: Int?
    }

    nonisolated struct Workers: Codable, Sendable {
        var idle: Int?
        var initializing: Int?
        var ready: Int?
        var running: Int?
        var throttled: Int?
        var unhealthy: Int?
    }
}

nonisolated struct GeoIPResponse: Codable, Sendable {
    /// IP → ISO country code, or null when private or unknown.
    var countries: [String: String?]?
    var source: String?
}

nonisolated struct BridgeAuditEntry: Codable, Sendable, Hashable {
    var t: Timestamp?
    var ip: String?
    var action: String?
    var target: String?
    /// nil for "requested" entries.
    var ok: Bool?
    var detail: String?
}

nonisolated struct BridgeAuditResponse: Codable, Sendable {
    var entries: [BridgeAuditEntry]?
}

nonisolated enum BridgeError: Error, Equatable, Sendable {
    case notConfigured
    case tokenRejected
    case lockedOut(retryAfter: Int)
    case busy(String)
    case http(Int, String?)
    case transport(String)
    case decoding(String)

    var message: String {
        switch self {
        case .notConfigured: "Set the ops bridge URL and token in Settings."
        case .tokenRejected: "The bridge rejected the token. Check it in Settings."
        case .lockedOut(let s): "The bridge has locked this phone out after failed tokens. Try again in \(Durations.short(Double(s)))."
        case .busy(let why): why
        case .http(let code, let why): why ?? "The bridge returned HTTP \(code)."
        case .transport(let detail): "Couldn't reach the bridge (it's LAN-only): \(detail)"
        case .decoding(let detail): "Unexpected bridge response: \(detail)"
        }
    }
}

/// Container restarts the ladder's Tiers 4–5 need. `OpsBridgeClient` conforms;
/// tests use a fake.
nonisolated protocol BridgeControl: Sendable {
    func restart(_ container: String) async throws -> BridgeRestartResult
    func restartStack() async throws -> BridgeStackResult
}

actor OpsBridgeClient: BridgeControl {
    private let settings: AppSettings
    private let session: URLSession

    init(settings: AppSettings) {
        self.settings = settings
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
    }

    /// A pasted token, cleaned up: surrounding spaces and line breaks removed.
    /// nil when empty or when whitespace remains inside.
    nonisolated static func normalizeToken(_ raw: String) -> String? {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !token.contains(where: \.isWhitespace) else { return nil }
        return token
    }

    /// "1fd4… (64 characters)": enough to compare with the server's copy.
    nonisolated static func savedTokenSummary() -> String? {
        guard let data = Keychain.read(.bridgeToken), let token = String(data: data, encoding: .utf8) else { return nil }
        return "\(token.prefix(4))… (\(token.count) characters)"
    }

    /// True when a URL and token are stored. Nothing is sent otherwise.
    @MainActor static func isConfigured(_ settings: AppSettings) -> Bool {
        !settings.bridgeURL.trimmingCharacters(in: .whitespaces).isEmpty && Keychain.read(.bridgeToken) != nil
    }

    /// Public liveness check; needs no token.
    func ping() async throws {
        let _: [String: String] = try await call("health", authenticated: false)
    }

    func containers() async throws -> BridgeContainersResponse { try await call("containers") }

    /// Restarts one allowlisted container and waits (up to 2 min) for it to be healthy.
    func restart(_ container: String) async throws -> BridgeRestartResult {
        try await call("containers/\(container)/restart", method: "POST", timeout: 180)
    }

    /// Controller → broadcast → caddy → web, waiting for health between steps.
    /// Runs to the end on the bridge even if this request is cut off.
    func restartStack() async throws -> BridgeStackResult {
        try await call("stack/restart", method: "POST", timeout: 600)
    }

    func runpodHealth() async throws -> RunPodHealth { try await call("runpod/health") }

    func geoip(_ ips: [String]) async throws -> GeoIPResponse {
        try await call("geoip", method: "POST", body: try JSONEncoder().encode(["ips": ips]))
    }

    func audit(limit: Int = 20) async throws -> BridgeAuditResponse {
        try await call("audit?limit=\(limit)")
    }

    private func call<T: Decodable & Sendable>(
        _ path: String,
        method: String = "GET",
        authenticated: Bool = true,
        timeout: TimeInterval = 15,
        body: Data? = nil
    ) async throws -> T {
        let (base, token) = await MainActor.run { (settings.bridgeURL.trimmingCharacters(in: .whitespaces), Keychain.read(.bridgeToken)) }
        guard let url = URL(string: base.hasSuffix("/") ? base + path : base + "/" + path) else { throw BridgeError.notConfigured }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if authenticated {
            guard let token, let value = String(data: token, encoding: .utf8) else { throw BridgeError.notConfigured }
            request.setValue("Bearer \(value)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw BridgeError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw BridgeError.transport("No HTTP response.") }
        let serverMessage = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error
        switch http.statusCode {
        case 200..<300:
            do {
                return try JSONDecoder().decode(T.self, from: data)
            } catch {
                throw BridgeError.decoding("\(path): \(error)")
            }
        case 401: throw BridgeError.tokenRejected
        case 429: throw BridgeError.lockedOut(retryAfter: Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 900)
        case 409: throw BridgeError.busy(serverMessage ?? "The bridge is busy.")
        default: throw BridgeError.http(http.statusCode, serverMessage)
        }
    }
}
