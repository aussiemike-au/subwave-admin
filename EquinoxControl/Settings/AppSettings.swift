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

    static let defaultPublicURL = "https://equinoxradio.app/api"
    static let defaultLANURL = "http://192.168.2.11:7700/api"

    /// `/debug` is ~1.2 MB per call, so it never polls faster than this.
    static let minimumDebugPollSeconds: Double = 10

    var endpoint: Endpoint { didSet { save(endpoint.rawValue, "endpoint") } }
    var publicURL: String { didSet { save(publicURL, "publicURL") } }
    var lanURL: String { didSet { save(lanURL, "lanURL") } }
    var bridgeURL: String { didSet { save(bridgeURL, "bridgeURL") } }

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
        publicURL = defaults.string(forKey: "publicURL") ?? Self.defaultPublicURL
        lanURL = defaults.string(forKey: "lanURL") ?? Self.defaultLANURL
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
        let raw = endpoint == .lan ? lanURL : publicURL
        let fallback = endpoint == .lan ? Self.defaultLANURL : Self.defaultPublicURL
        return URL(string: raw.trimmingCharacters(in: .whitespaces)) ?? URL(string: fallback)!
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
