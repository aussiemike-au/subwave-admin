import Foundation
import Observation

/// Non-secret preferences, persisted in UserDefaults. Secrets live in the Keychain.
@Observable
final class AppSettings {
    enum Endpoint: String, CaseIterable, Identifiable {
        case publicInternet = "public"
        case lan

        var id: String { rawValue }
        var label: String { self == .lan ? "LAN" : "Public" }
    }

    /// New installs start blank; the setup wizard asks for the station's address.
    static let defaultPublicURL = ""
    static let defaultLANURL = ""
    /// What builds before the wizard used, kept for installs that already relied on them.
    private static let legacyPublicURL = "https://equinoxradio.app/api"
    private static let legacyLANURL = "http://192.168.2.11:7700/api"
    /// Never reached: stands in for an unset address so requests fail cleanly.
    private static let unsetURL = URL(string: "https://station-not-set.invalid/api")!

    /// `/debug` is ~1.2 MB per call, so it never polls faster than this.
    static let minimumDebugPollSeconds: Double = 10

    var endpoint: Endpoint { didSet { save(endpoint.rawValue, "endpoint") } }
    var publicURL: String { didSet { save(publicURL, "publicURL") } }
    var lanURL: String { didSet { save(lanURL, "lanURL") } }
    var bridgeURL: String { didSet { save(bridgeURL, "bridgeURL") } }
    /// The setup wizard has been finished (or skipped) once.
    var onboarded: Bool { didSet { save(onboarded, "onboarded") } }

    /// A station address has been set for the selected endpoint.
    var isStationConfigured: Bool {
        !(endpoint == .lan ? lanURL : publicURL).trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// "myradio.app" or "https://myradio.app/admin" → "https://myradio.app/api".
    /// Plain http is kept for a LAN address someone typed with it.
    static func apiURL(fromStationAddress raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard var parts = URLComponents(string: s), let host = parts.host, !host.isEmpty,
              parts.scheme == "https" || parts.scheme == "http" else { return nil }
        // Keep any sub-path the station lives under, minus a pasted page path.
        var path = parts.path
        for suffix in ["/admin", "/listen", "/api"] {
            if let r = path.range(of: suffix) { path = String(path[..<r.lowerBound]) }
        }
        while path.hasSuffix("/") { path.removeLast() }
        parts.path = path + "/api"
        parts.query = nil
        parts.fragment = nil
        return parts.string
    }

    var livePollSeconds: Double { didSet { save(livePollSeconds, "livePollSeconds") } }
    var sessionPollSeconds: Double { didSet { save(sessionPollSeconds, "sessionPollSeconds") } }
    var connectionsPollSeconds: Double { didSet { save(connectionsPollSeconds, "connectionsPollSeconds") } }
    var interactionsPollSeconds: Double { didSet { save(interactionsPollSeconds, "interactionsPollSeconds") } }
    var debugPollSeconds: Double { didSet { save(debugPollSeconds, "debugPollSeconds") } }
    var debugOnCellular: Bool { didSet { save(debugOnCellular, "debugOnCellular") } }

    /// Station policy from the last credential check (`values.llm.pauseWhenEmpty`).
    /// nil until credentials have been verified once.
    private(set) var pauseWhenEmpty: Bool? { didSet { saveOptional(pauseWhenEmpty, "pauseWhenEmpty") } }
    /// `values.stream.idleWhenEmpty`: whether `/state.streamIdle` can ever be true.
    private(set) var idleWhenEmpty: Bool? { didSet { saveOptional(idleWhenEmpty, "idleWhenEmpty") } }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        endpoint = defaults.string(forKey: "endpoint").flatMap(Endpoint.init(rawValue:)) ?? .publicInternet
        // An install from before the wizard has used the app (it stored a sign-in
        // state) but may never have saved the addresses it ran on: keep those.
        let existingInstall = defaults.object(forKey: "adminCredentialState") != nil
        publicURL = defaults.string(forKey: "publicURL") ?? (existingInstall ? Self.legacyPublicURL : Self.defaultPublicURL)
        lanURL = defaults.string(forKey: "lanURL") ?? (existingInstall ? Self.legacyLANURL : Self.defaultLANURL)
        onboarded = defaults.object(forKey: "onboarded") as? Bool ?? existingInstall
        bridgeURL = defaults.string(forKey: "bridgeURL") ?? ""
        livePollSeconds = defaults.object(forKey: "livePollSeconds") as? Double ?? 5
        sessionPollSeconds = defaults.object(forKey: "sessionPollSeconds") as? Double ?? 10
        connectionsPollSeconds = defaults.object(forKey: "connectionsPollSeconds") as? Double ?? 15
        interactionsPollSeconds = defaults.object(forKey: "interactionsPollSeconds") as? Double ?? 30
        debugPollSeconds = max(Self.minimumDebugPollSeconds, defaults.object(forKey: "debugPollSeconds") as? Double ?? 10)
        debugOnCellular = defaults.bool(forKey: "debugOnCellular")
        pauseWhenEmpty = defaults.object(forKey: "pauseWhenEmpty") as? Bool
        idleWhenEmpty = defaults.object(forKey: "idleWhenEmpty") as? Bool
    }

    func recordPolicy(_ probe: SettingsProbe) {
        pauseWhenEmpty = probe.values?.llm?.pauseWhenEmpty
        idleWhenEmpty = probe.values?.stream?.idleWhenEmpty
    }

    /// The `/api` base for the selected endpoint.
    var apiBaseURL: URL {
        let raw = (endpoint == .lan ? lanURL : publicURL).trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty, let url = URL(string: raw), url.host != nil else { return Self.unsetURL }
        return url
    }

    /// Resolves a server path such as `/cover/<id>` or a feed's `/persona-avatar/<id>`
    /// (which arrive without `/api`).
    func apiURL(_ path: String) -> URL {
        apiBaseURL.appending(path: path.hasPrefix("/") ? String(path.dropFirst()) : path)
    }

    func coverURL(_ subsonicID: String?) -> URL? {
        guard let id = subsonicID, !id.isEmpty else { return nil }
        return apiURL("cover/\(id)")
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }

    private func saveOptional(_ value: Any?, _ key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}
