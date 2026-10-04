import Foundation

nonisolated enum SubWaveError: Error, Equatable, Sendable {
    /// No admin credentials stored. Nothing was sent.
    case noCredentials
    /// Credentials are stored but not yet verified. Nothing was sent.
    case notVerified
    /// A previous request got 401. Nothing was sent.
    case credentialsRejected
    /// 429: every admin request is refused until then, even with the right password.
    case lockedOut(until: Date)
    /// 503 `{status:"starting"}`: the controller is booting.
    case starting
    case http(status: Int)
    /// 400, 404 or 409 with the server's `{error, reason}`.
    case refused(status: Int, reason: String?, message: String?)
    case transport(String)
    case decoding(String)

    var message: String {
        switch self {
        case .noCredentials: "Admin credentials aren't set."
        case .notVerified: "Admin credentials haven't been verified yet."
        case .credentialsRejected: "The admin password was rejected."
        case .lockedOut: "Admin access is locked out after too many failed attempts."
        case .starting: "The controller is restarting."
        case .http(let status): "The server returned HTTP \(status)."
        case .refused(let status, _, let message): message ?? "The server refused the request (HTTP \(status))."
        case .transport(let detail): detail
        case .decoding(let detail): "Unexpected response: \(detail)"
        }
    }

    /// True for errors the admin gate raised without sending anything.
    var isGate: Bool {
        switch self {
        case .noCredentials, .notVerified, .credentialsRejected, .lockedOut: true
        default: false
        }
    }
}

nonisolated enum QueueRemoveOutcome: Sendable, Equatable {
    case removed
    /// 409 `already-playing`: locked in, it will play.
    case alreadyPlaying
    /// 409 `not-queued`: already gone.
    case notQueued
}

/// The one client for Sub Wave's public and admin routes. See docs/API_MAP.md.
actor SubWaveClient {
    private let settings: AppSettings
    private let access: AdminAccess
    private let urlSession: URLSession

    init(settings: AppSettings, access: AdminAccess) {
        self.settings = settings
        self.access = access

        let config = URLSessionConfiguration.ephemeral
        // Basic auth is set per request. Never let URLSession store or replay it.
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        urlSession = URLSession(configuration: config)
    }

    // MARK: Public routes

    func health() async throws -> HealthResponse { try await get("health") }
    func nowPlaying() async throws -> NowPlayingResponse { try await get("now-playing") }
    func state() async throws -> StateResponse { try await get("state") }
    func session() async throws -> SessionResponse { try await get("session") }
    func schedule() async throws -> ScheduleResponse { try await get("schedule") }

    // MARK: Admin routes

    /// Checks credentials once with `GET /settings`, as the web admin does, and
    /// keeps the station policies the Live tab needs. It's heavy server-side, so never poll it.
    func validateCredentials() async throws {
        let data = try await send("settings", admin: true, validation: true)
        if let probe = try? JSONDecoder().decode(SettingsProbe.self, from: data) {
            await settings.recordPolicy(probe)
        }
    }

    func nextChange() async throws -> NextChangeResponse { try await get("schedule/next-change", admin: true) }
    /// ~1.2 MB per call. Only while the why-panel is open, ≥10 s apart.
    func debug() async throws -> DebugResponse { try await get("debug", admin: true) }
    func requests() async throws -> RequestsResponse { try await get("requests", admin: true) }
    func likes(limit: Int = 30) async throws -> LikesResponse {
        try await get("likes", query: [URLQueryItem(name: "limit", value: String(limit))], admin: true)
    }
    /// Slow (up to ~8 s): four sequential Icecast calls server-side.
    func connections() async throws -> ConnectionsResponse {
        try await get("listeners/connections", admin: true, timeout: 20)
    }

    // MARK: Stats (admin)

    /// One sample a minute; 7 days is about 10,000 samples.
    func listenerHistory(sinceMinutes: Int) async throws -> ListenerHistory {
        try await get("listeners", query: [URLQueryItem(name: "sinceMinutes", value: String(sinceMinutes))], admin: true)
    }

    func audience(sinceMinutes: Int) async throws -> AudienceResponse {
        try await get("audience", query: [URLQueryItem(name: "sinceMinutes", value: String(sinceMinutes))], admin: true)
    }

    func stats() async throws -> StatsResponse { try await get("stats", admin: true) }

    // MARK: Debug reads (admin; safe to poll)

    /// Running containers' CPU and memory.
    func system() async throws -> SystemResponse { try await get("system", admin: true) }
    func doctorSummary() async throws -> DoctorSummary { try await get("doctor/summary", admin: true) }
    func doctorLast() async throws -> DoctorLast { try await get("doctor/last", admin: true) }
    /// Cached ~20 s server-side.
    func navidromePing() async throws -> NavidromePing { try await get("doctor/navidrome", admin: true) }

    // MARK: Debug actions (admin). Only ever called from a confirmed ladder step.

    func refreshPlaylist() async throws { _ = try await post("dj/refresh-playlist") as OKResponse }
    func resetSubsonicTracker() async throws { _ = try await post("debug/subsonic/reset") as OKResponse }

    /// In memory only: reverts to on when the controller restarts.
    func setAutoPick(_ on: Bool) async throws -> Bool? {
        (try await post("auto-pick", body: ["on": .bool(on)]) as ToggleResponse).autoPick
    }

    /// In memory only: reverts to on when the controller restarts.
    func setAutoLink(_ on: Bool) async throws -> Bool? {
        (try await post("dj/auto-link", body: ["on": .bool(on)]) as ToggleResponse).autoLink
    }

    func restartMixer() async throws { _ = try await post("restart-mixer") as OKResponse }
    func stopStream() async throws { _ = try await post("stream-stop") as OKResponse }
    func startStream() async throws { _ = try await post("stream-start") as OKResponse }

    /// `GET /doctor/stream`: an action despite being a GET. It runs every check,
    /// overwrites the last report, discards the last review, and runs a paid
    /// web search. Sections arrive as server-sent events, then the report.
    func runDoctor(onSection: @escaping @Sendable (DoctorSection) async -> Void) async throws -> DoctorReport {
        let request = try await makeRequest("doctor/stream", method: "GET", query: [], admin: true,
                                            validation: false, timeout: 180, body: nil)
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await urlSession.bytes(for: request)
        } catch {
            throw Self.transportError(error)
        }
        if (response as? HTTPURLResponse)?.statusCode != 200 {
            var data = Data()
            for try await byte in bytes { data.append(byte) }
            try await check(response, data: data, admin: true)
        }
        await access.recordSuccess()

        var event = ""
        for try await line in bytes.lines {
            if line.hasPrefix("event:") {
                event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("data:") {
                let json = Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8)
                switch event {
                case "section":
                    if let section = try? JSONDecoder().decode(DoctorSection.self, from: json) { await onSection(section) }
                case "done":
                    return try JSONDecoder().decode(DoctorReport.self, from: json)
                case "error":
                    let body = try? JSONDecoder().decode(ErrorBody.self, from: json)
                    throw SubWaveError.transport(body?.error ?? "The doctor run failed.")
                default:
                    break
                }
            }
        }
        throw SubWaveError.transport("The doctor run ended without a report.")
    }

    // MARK: Producer (admin, except similar-tracks)

    func skip() async throws -> SkipResponse { try await post("dj/skip") }

    /// Appends to the end of `upcoming` as `requestedBy: "studio"`. 409 = blocklisted.
    func queueTrack(_ track: LibraryTrack) async throws -> QueueTrackResponse {
        try await post("dj/queue-track", body: track.queueBody)
    }

    /// Removes the first `upcoming` match. The server tries to recall `sent` items from Liquidsoap.
    func removeFromQueue(subsonicID: String) async throws -> QueueRemoveOutcome {
        do {
            _ = try await send("dj/queue/\(subsonicID)", method: "DELETE", admin: true)
            return .removed
        } catch SubWaveError.refused(status: 409, reason: let reason, message: _) where reason == "already-playing" {
            return .alreadyPlaying
        } catch SubWaveError.refused(status: 409, reason: let reason, message: _) where reason == "not-queued" {
            return .notQueued
        }
    }

    func search(_ query: String, limit: Int = 5, offset: Int = 0) async throws -> LibraryResults {
        try await get("dj/search", query: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
        ], admin: true)
    }

    func recent(limit: Int = 30) async throws -> LibraryResults {
        try await get("dj/recent", query: [URLQueryItem(name: "limit", value: String(limit))], admin: true)
    }

    func playlists() async throws -> PlaylistsResponse { try await get("dj/playlists", admin: true) }

    func playlist(id: String) async throws -> PlaylistResponse { try await get("playlists/\(id)", admin: true) }

    /// Station-gated, not Basic: open while the station is public.
    func similarTracks(to subsonicID: String, limit: Int = 5) async throws -> SimilarTracksResponse {
        try await get("similar-tracks", query: [
            URLQueryItem(name: "id", value: subsonicID),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
    }

    /// Lands at the next track boundary. `showId` nil = Default programming;
    /// `minutes` nil = until the schedule changes.
    func startTakeover(showId: String?, minutes: Int?) async throws -> OverrideResponse {
        var body: [String: JSONValue] = ["showId": showId.map(JSONValue.string) ?? .null]
        if let minutes {
            body["until"] = .string("fixed")
            body["minutes"] = .number(Double(minutes))
        } else {
            body["until"] = .string("schedule-change")
        }
        return try await post("schedule/override", body: body)
    }

    func endTakeover() async throws {
        _ = try await send("schedule/override", method: "DELETE", admin: true)
    }

    // MARK: Plumbing

    private func post<T: Decodable & Sendable>(_ path: String, body: [String: JSONValue]? = nil) async throws -> T {
        let encoded = try body.map { try JSONEncoder().encode($0) }
        let data = try await send(path, method: "POST", admin: true, body: encoded)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw SubWaveError.decoding("\(path): \(error)")
        }
    }

    private func get<T: Decodable & Sendable>(
        _ path: String,
        query: [URLQueryItem] = [],
        admin: Bool = false,
        timeout: TimeInterval? = nil
    ) async throws -> T {
        let data = try await send(path, query: query, admin: admin, timeout: timeout)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw SubWaveError.decoding("\(path): \(error)")
        }
    }

    private func send(
        _ path: String,
        method: String = "GET",
        query: [URLQueryItem] = [],
        admin: Bool,
        validation: Bool = false,
        timeout: TimeInterval? = nil,
        body: Data? = nil
    ) async throws -> Data {
        let request = try await makeRequest(path, method: method, query: query, admin: admin,
                                            validation: validation, timeout: timeout, body: body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            throw Self.transportError(error)
        }
        try await check(response, data: data, admin: admin)
        return data
    }

    private func makeRequest(
        _ path: String,
        method: String,
        query: [URLQueryItem],
        admin: Bool,
        validation: Bool,
        timeout: TimeInterval?,
        body: Data?
    ) async throws -> URLRequest {
        var url = await settings.apiBaseURL.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let timeout { request.timeoutInterval = timeout }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if admin {
            // Throws without sending if the gate is closed.
            let credentials = try await access.permit(validation: validation)
            request.setValue(credentials.authorizationHeader, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private static func transportError(_ error: Error) -> Error {
        if let url = error as? URLError, url.code == .cancelled { return CancellationError() }
        return SubWaveError.transport(error.localizedDescription)
    }

    /// Maps the status code, recording admin successes, rejections and lockouts.
    private func check(_ response: URLResponse, data: Data, admin: Bool) async throws {
        guard let http = response as? HTTPURLResponse else { throw SubWaveError.transport("No HTTP response.") }
        switch http.statusCode {
        case 200..<300:
            if admin { await access.recordSuccess() }
        case 401 where admin:
            await access.recordRejected()
            throw SubWaveError.credentialsRejected
        case 429 where admin:
            let seconds = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 15 * 60
            await access.recordLockout(retryAfter: seconds)
            throw SubWaveError.lockedOut(until: Date.now.addingTimeInterval(seconds))
        case 503:
            let body = try? JSONDecoder().decode(HealthResponse.self, from: data)
            throw body?.status == "starting" ? SubWaveError.starting : SubWaveError.http(status: 503)
        case 400, 404, 409:
            let body = try? JSONDecoder().decode(ErrorBody.self, from: data)
            throw SubWaveError.refused(status: http.statusCode, reason: body?.reason, message: body?.error)
        default:
            throw SubWaveError.http(status: http.statusCode)
        }
    }
}
