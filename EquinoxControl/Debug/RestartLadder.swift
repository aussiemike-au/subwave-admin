import Foundation
import Observation

/// The station actions the ladder can take. `SubWaveClient` conforms; tests and
/// simulator previews use `DryRunStation`, which never touches the network.
nonisolated protocol StationControl: Sendable {
    func refreshPlaylist() async throws
    func resetSubsonicTracker() async throws
    func setAutoPick(_ on: Bool) async throws -> Bool?
    func setAutoLink(_ on: Bool) async throws -> Bool?
    func restartMixer() async throws
    func stopStream() async throws
    func startStream() async throws
    func health() async throws -> HealthResponse
    func nowPlaying() async throws -> NowPlayingResponse
}

extension SubWaveClient: StationControl {}

/// The restart ladder, least to most disruptive (spec §5.4). Tiers 4–5 need the
/// ops bridge (Phase 5).
enum LadderStep: Hashable, Identifiable {
    case refreshPlaylist
    case resetSubsonic
    case autoPick(on: Bool)
    case autoLink(on: Bool)
    case restartMixer
    case stopStream
    case startStream

    var id: String { title }

    var tier: Int {
        switch self {
        case .refreshPlaylist, .resetSubsonic, .autoPick, .autoLink: 1
        case .restartMixer: 2
        case .stopStream, .startStream: 3
        }
    }

    var title: String {
        switch self {
        case .refreshPlaylist: "Rebuild fallback playlist"
        case .resetSubsonic: "Reset Subsonic tracker"
        case .autoPick(let on): on ? "Turn AI picking on" : "Turn AI picking off"
        case .autoLink(let on): on ? "Turn DJ links on" : "Turn DJ links off"
        case .restartMixer: "Restart mixer"
        case .stopStream: "Stop broadcast"
        case .startStream: "Start broadcast"
        }
    }

    var systemImage: String {
        switch self {
        case .refreshPlaylist: "arrow.triangle.2.circlepath"
        case .resetSubsonic: "gauge.with.dots.needle.0percent"
        case .autoPick: "sparkles"
        case .autoLink: "mic"
        case .restartMixer: "slider.vertical.3"
        case .stopStream: "stop.circle"
        case .startStream: "play.circle"
        }
    }

    var route: String {
        switch self {
        case .refreshPlaylist: "POST /dj/refresh-playlist"
        case .resetSubsonic: "POST /debug/subsonic/reset"
        case .autoPick(let on): "POST /auto-pick {on: \(on)}"
        case .autoLink(let on): "POST /dj/auto-link {on: \(on)}"
        case .restartMixer: "POST /restart-mixer"
        case .stopStream: "POST /stream-stop"
        case .startStream: "POST /stream-start"
        }
    }

    /// Exactly what listeners will hear.
    var listenerImpact: String {
        switch self {
        case .refreshPlaylist:
            "Nothing. The fallback auto-playlist is rebuilt in the background."
        case .resetSubsonic:
            "Nothing. It only zeroes the Navidrome call statistics on this page."
        case .autoPick(let on):
            on ? "The DJ starts choosing tracks again from the next pick."
               : "No change to what's playing now. After the queue runs out, music comes from the auto playlist instead of the DJ's picks."
        case .autoLink(let on):
            on ? "The DJ talks between tracks again."
               : "No change to what's playing now. The DJ stops talking between tracks."
        case .restartMixer:
            "A few seconds of dead air, covered by listeners' buffers and the emergency track. Nobody is disconnected."
        case .stopStream:
            "Off air. Listeners hear nothing until you start the broadcast again. The mixer keeps running."
        case .startStream:
            "The broadcast comes back on air from whatever the mixer is playing now."
        }
    }

    /// Anything else worth knowing before confirming.
    var note: String? {
        switch self {
        case .autoPick, .autoLink:
            "Held in memory only: it reverts to on when the controller restarts."
        case .restartMixer:
            "Use this when the mixer is stuck or silent. Liquidsoap restarts by itself."
        case .stopStream:
            "Nothing restarts it automatically. Start it again from this ladder."
        default:
            nil
        }
    }

    /// Tier 3+ needs Face ID and press-and-hold (spec §5.4).
    var needsStrongConfirmation: Bool { tier >= 3 }

    /// Whether the station should come back by itself, so the watcher waits for it.
    var expectsRecovery: Bool {
        switch self {
        case .restartMixer, .startStream: true
        default: false
        }
    }

    func perform(on station: any StationControl) async throws -> String {
        switch self {
        case .refreshPlaylist:
            try await station.refreshPlaylist()
            return "Fallback playlist rebuilt."
        case .resetSubsonic:
            try await station.resetSubsonicTracker()
            return "Subsonic tracker reset."
        case .autoPick(let on):
            let now = try await station.setAutoPick(on)
            return "AI picking is \(now ?? on ? "on" : "off")."
        case .autoLink(let on):
            let now = try await station.setAutoLink(on)
            return "DJ links are \(now ?? on ? "on" : "off")."
        case .restartMixer:
            try await station.restartMixer()
            return "Mixer restart requested."
        case .stopStream:
            try await station.stopStream()
            return "Broadcast stopped. Off air."
        case .startStream:
            try await station.startStream()
            return "Broadcast start requested."
        }
    }
}

/// A local, timestamped record of every ladder action (spec §5.4). Kept in
/// UserDefaults on this device only; the last 100 entries.
@Observable
final class ActionLog {
    struct Entry: Codable, Identifiable, Hashable {
        var id = UUID()
        var at: Date
        var action: String
        var route: String
        var ok: Bool
        var detail: String
    }

    private(set) var entries: [Entry]

    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "actionLog"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    func record(_ step: LadderStep, ok: Bool, detail: String) {
        entries.insert(Entry(at: .now, action: step.title, route: step.route, ok: ok, detail: detail), at: 0)
        if entries.count > 100 { entries.removeLast(entries.count - 100) }
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Self.key) }
    }
}

/// What the station looks like after an action, polled from `/health` and
/// `/now-playing`. 503 `starting` reads as "coming back", not a failure.
struct RecoverySnapshot: Equatable {
    enum Controller: Equatable {
        case onAir
        case starting
        case unreachable(String)
    }

    var at: Date
    var controller: Controller
    var streamOnline: Bool?
    var title: String?

    var isHealthy: Bool { controller == .onAir && streamOnline == true }
}

/// Polls after an action until the station is healthy again (for steps that
/// expect recovery) or for a short settle period otherwise.
struct RecoveryWatcher {
    let station: any StationControl
    var interval: Duration = .seconds(2)
    var maxPolls = 30

    func watch(expectsRecovery: Bool, update: (RecoverySnapshot) -> Void) async -> RecoverySnapshot? {
        var last: RecoverySnapshot?
        for poll in 0..<maxPolls {
            if Task.isCancelled { break }
            let snapshot = await snapshot()
            update(snapshot)
            last = snapshot
            if expectsRecovery ? snapshot.isHealthy : poll >= 2 { break }
            try? await Task.sleep(for: interval)
        }
        return last
    }

    func snapshot() async -> RecoverySnapshot {
        let controller: RecoverySnapshot.Controller
        do {
            let health = try await station.health()
            controller = health.status == "starting" ? .starting : .onAir
        } catch SubWaveError.starting {
            controller = .starting
        } catch {
            controller = .unreachable(PickNextFlow.describe(error))
        }
        let np = try? await station.nowPlaying()
        return RecoverySnapshot(at: .now, controller: controller, streamOnline: np?.streamOnline, title: np?.nowPlaying?.title)
    }
}

#if DEBUG
/// Never touches the network. For tests and fixture-driven simulator checks.
actor DryRunStation: StationControl {
    private(set) var calls: [String] = []
    var failNext: SubWaveError?
    private var healthScript: [Result<HealthResponse, SubWaveError>]
    private var streamOnline = true

    init(healthScript: [Result<HealthResponse, SubWaveError>] = []) {
        self.healthScript = healthScript
    }

    func setFailNext(_ error: SubWaveError?) { failNext = error }

    private func act(_ name: String) throws {
        calls.append(name)
        if let error = failNext {
            failNext = nil
            throw error
        }
    }

    func refreshPlaylist() async throws { try act("refreshPlaylist") }
    func resetSubsonicTracker() async throws { try act("resetSubsonic") }
    func setAutoPick(_ on: Bool) async throws -> Bool? { try act("autoPick \(on)"); return on }
    func setAutoLink(_ on: Bool) async throws -> Bool? { try act("autoLink \(on)"); return on }
    func restartMixer() async throws { try act("restartMixer") }
    func stopStream() async throws { try act("stopStream"); streamOnline = false }
    func startStream() async throws { try act("startStream"); streamOnline = true }

    func health() async throws -> HealthResponse {
        guard !healthScript.isEmpty else { return HealthResponse(status: "on-air") }
        return try healthScript.removeFirst().get()
    }

    func nowPlaying() async throws -> NowPlayingResponse {
        NowPlayingResponse(streamOnline: streamOnline)
    }
}
#endif
