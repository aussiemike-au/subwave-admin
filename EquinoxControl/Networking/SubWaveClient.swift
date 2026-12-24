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
    /// 403 `code: "scope"`: the device token is valid but wasn't paired with this scope.
    case scope(needs: String)
    /// `POST /pair` refused the code.
    case pairing(String)
    case transport(String)
    case decoding(String)

    var message: String {
        switch self {
        case .noCredentials: "This device isn't paired and no admin login is saved."
        case .notVerified: "Admin credentials haven't been verified yet."
        case .credentialsRejected: "The station rejected this device's sign-in. Pair again (or re-enter the password) in Settings."
        case .scope(let needs): "This device's token doesn't have the \(needs) scope. Pair again with \(needs) ticked to use this."
        case .pairing(let message): message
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

    /// Checks the active credential once. A device token is checked with
    /// `GET /tokens/me` (which also refreshes its scopes); the password with
    /// `GET /settings`, as the web admin does, keeping the station policies the
    /// Live tab needs. `/settings` is heavy server-side, so never poll it.
    func validateCredentials() async throws {
        if await access.usesToken {
            let data = try await send("tokens/me", admin: true, validation: true)
            if let me = try? JSONDecoder().decode(TokenMe.self, from: data), me.kind == "token" {
                await access.updatePairing(PairedDevice(id: me.id, name: me.name, scopes: me.scopes ?? []))
            }
            return
        }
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

    // MARK: Device pairing (SUB/WAVE 1.38)

    /// `POST /pair`: trades the 6-digit code shown in the web admin for an
    /// operator token, and stores it. Public route; wrong codes count against
    /// the code (five burn it), not against the admin lockout.
    func pair(code: String, name: String) async throws -> PairedDevice {
        let body = try JSONEncoder().encode(["code": code, "name": name])
        let request = try await makeRequest("pair", method: "POST", query: [], admin: false,
                                            validation: false, timeout: nil, body: body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            throw Self.transportError(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let refusal = try? JSONDecoder().decode(PairRefusal.self, from: data)
            switch (status, refusal?.code) {
            case (401, _):
                let left = refusal?.triesLeft.map { " \($0) \($0 == 1 ? "try" : "tries") left." } ?? ""
                throw SubWaveError.pairing("That isn't the code the station shows.\(left)")
            case (404, "no-code"):
                throw SubWaveError.pairing("No pairing code is open. Make one in the web admin (they last 5 minutes).")
            case (410, _):
                throw SubWaveError.pairing("Too many wrong codes, so that one is burned. Make a new one in the web admin.")
            case (429, _):
                throw SubWaveError.pairing("Too many pairing tries. Wait a minute.")
            case (404, _), (405, _):
                throw SubWaveError.pairing("This station doesn't support pairing. It needs SUB/WAVE 1.38 or later.")
            default:
                throw SubWaveError.pairing(refusal?.error ?? "Pairing failed (HTTP \(status)).")
            }
        }
        let issued: PairResponse
        do {
            issued = try JSONDecoder().decode(PairResponse.self, from: data)
        } catch {
            throw SubWaveError.decoding("pair: \(error)")
        }
        let device = PairedDevice(id: issued.id, name: issued.name, scopes: issued.scopes ?? [])
        try await access.storeToken(issued.token, device: device)
        return device
    }

    /// `DELETE /tokens/me`: revokes this device's token on the server. The
    /// caller forgets it locally whatever happens here.
    func unpair() async throws {
        _ = try await send("tokens/me", method: "DELETE", admin: true)
    }

    // MARK: Seams (read; asks need `air`)

    /// In-memory read, safe at about 1 s near a seam.
    func seam() async throws -> SeamRead { try await get("dj/seam", admin: true) }

    /// `effect` nil clears this side's ask; "normal" asks for a plain crossfade.
    func askSeam(expectId: String, effect: String?, side: SeamSide) async throws -> SeamAskResponse {
        try await post("dj/seam/ask", body: [
            "expectId": .string(expectId),
            "effect": effect.map(JSONValue.string) ?? .null,
            "side": .string(side.rawValue),
        ])
    }

    // MARK: Setup

    /// Checks a station for the setup wizard, all without credentials:
    /// `/health` (reachable), `/now-playing` (its name), and whether it can pair.
    /// The pairing probe is `POST /pair {}`: 1.38+ answers 400 (no code given)
    /// before counting any try; older stations answer 404.
    func probeStation() async throws -> StationProbe {
        let health: HealthResponse = try await get("health")
        let name = (try? await nowPlaying())?.dj?.station
        var pairing: Bool?
        if let request = try? await makeRequest("pair", method: "POST", query: [], admin: false,
                                                validation: false, timeout: 10, body: Data("{}".utf8)),
           let (_, response) = try? await urlSession.data(for: request),
           let status = (response as? HTTPURLResponse)?.statusCode {
            pairing = status == 400 ? true : (status == 404 || status == 405 ? false : nil)
        }
        return StationProbe(status: health.status, name: name, pairing: pairing)
    }

    /// `GET /sfx` (read): the station's sound effects, for the jingle pads.
    func soundEffects() async throws -> [SoundEffect] {
        (try await get("sfx", admin: true) as SoundEffectsResponse).sfx ?? []
    }

    // MARK: Sound effects (air)

    /// `POST /sfx/<name>/play`: airs at once over the music, which dips under it.
    func playSfx(_ name: String) async throws {
        // URL.appending(path:) escapes it.
        _ = try await send("sfx/\(name)/play", method: "POST", admin: true)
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
            let authorization = try await access.permit(validation: validation)
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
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
        case 403 where admin:
            // A token refused by scope is valid: never mark it rejected.
            if let body = try? JSONDecoder().decode(PairRefusal.self, from: data), body.code == "scope" {
                throw SubWaveError.scope(needs: body.needs ?? "admin")
            }
            throw SubWaveError.http(status: 403)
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
