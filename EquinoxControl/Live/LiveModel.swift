import Foundation
import Observation

/// Polls the routes behind the Live tab (spec §5.1). Runs only while the tab is
/// on screen and the app is active and unlocked; the view cancels `run()` otherwise.
@Observable
final class LiveModel {
    enum StationStatus: Equatable {
        case unknown
        case ok
        /// 503 `starting`: coming back, not down.
        case restarting
        case unreachable(String)
    }

    private(set) var status: StationStatus = .unknown
    private(set) var nowPlaying: NowPlayingResponse?
    private(set) var state: StateResponse?
    private(set) var session: SessionResponse?
    private(set) var schedule: ScheduleResponse?
    private(set) var nextChange: NextChangeResponse?
    private(set) var debug: DebugResponse?
    private(set) var connections: ConnectionsResponse?
    private(set) var requests: RequestsResponse?
    private(set) var likes: LikesResponse?
    private(set) var lastUpdated: Date?

    /// Per-feed error text for admin panels (nil when fine or when the gate is closed).
    private(set) var connectionsError: String?
    private(set) var debugError: String?

    @ObservationIgnored private let client: SubWaveClient
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let access: AdminAccess

    init(client: SubWaveClient, settings: AppSettings, access: AdminAccess) {
        self.client = client
        self.settings = settings
        self.access = access
    }

    var clock: StationClock {
        StationClock(identifier: nowPlaying?.timezone ?? state?.timezone ?? schedule?.timezone)
    }

    /// The live takeover, if any.
    var takeover: ScheduleOverride? { schedule?.override }

    /// When the current slot ends: the takeover's expiry, else the next grid change.
    var slotEndsAt: Date? {
        takeover?.expiresAt?.date ?? nextChange?.expiresAt?.date
    }

    enum DJPause: Equatable {
        case none
        /// `stream.idleWhenEmpty`: the whole programme is paused (`/state.streamIdle`).
        case streamIdle
        /// `llm.pauseWhenEmpty` with 0 listeners: no DJ LLM work; the auto playlist plays.
        case noListeners
        /// 0 listeners and auto-playlist music, but the policy hasn't been read yet.
        case probablyNoListeners
    }

    /// Why the DJ isn't picking right now, if it's because nobody's listening.
    /// Equinox runs `llm.pauseWhenEmpty` on and `stream.idleWhenEmpty` off, so
    /// `streamIdle` alone never shows it (API_MAP Discrepancies, item 17).
    var djPause: DJPause {
        if state?.streamIdle == true { return .streamIdle }
        guard nowPlaying?.listeners?.current == 0 else { return .none }
        switch settings.pauseWhenEmpty {
        case true?: return .noListeners
        case false?: return .none
        case nil: return state?.current?.source == .auto ? .probablyNoListeners : .none
        }
    }

    /// Picker notes from `djLog`, sorted by the track they're about. `ai-pick`
    /// and `queued` messages are "Title — Artist", so they're matched on title.
    struct PickNotes {
        var current: [DJLogEntry] = []
        var upcoming: [DJLogEntry] = []
        var earlier: [DJLogEntry] = []
    }

    var pickNotes: PickNotes {
        var notes = PickNotes()
        let currentTitle = state?.current?.title
        let upcomingTitles = (state?.upcoming ?? []).compactMap(\.title)
        for entry in state?.djLog ?? [] where DJLogEntry.whyKinds.contains(entry.kind ?? "") {
            let message = entry.message ?? ""
            if let currentTitle, message.hasPrefix(currentTitle) {
                notes.current.append(entry)
            } else if upcomingTitles.contains(where: { message.hasPrefix($0) }) {
                notes.upcoming.append(entry)
            } else {
                notes.earlier.append(entry)
            }
        }
        return notes
    }

    /// The current track and when it ends, when `/state` and `/now-playing` agree on it.
    var currentTrackEnd: (title: String?, endsAt: Date)? {
        guard let current = state?.current, let start = current.startedAt?.date,
              let track = nowPlaying?.nowPlaying, track.subsonicID == current.subsonicID,
              let duration = track.duration, duration > 0 else { return nil }
        return (track.title ?? current.title, start.addingTimeInterval(duration))
    }

    func show(id: String?) -> ShowSummary? {
        guard let id else { return nil }
        return schedule?.shows?.first { $0.id == id }
    }

    // MARK: Polling

    func run() async {
        await withDiscardingTaskGroup { group in
            group.addTask { @MainActor in await self.every({ self.settings.livePollSeconds }) { await self.refreshLive() } }
            group.addTask { @MainActor in await self.every({ self.settings.sessionPollSeconds }) { await self.refreshSession() } }
            group.addTask { @MainActor in await self.every({ 60 }) { await self.refreshSchedule() } }
            group.addTask { @MainActor in await self.every({ self.settings.connectionsPollSeconds }) { await self.refreshConnections() } }
            group.addTask { @MainActor in await self.every({ self.settings.interactionsPollSeconds }) { await self.refreshInteractions() } }
        }
    }

    /// The why-panel's `/debug` loop. The view runs it only while the panel is
    /// open, and never on an expensive network unless the user opted in.
    func runDebug() async {
        await every({ max(AppSettings.minimumDebugPollSeconds, self.settings.debugPollSeconds) }) {
            await self.refreshDebug()
        }
    }

    /// Pull-to-refresh: everything except `/debug`.
    func refreshAll() async {
        async let live: Void = refreshLive()
        async let session: Void = refreshSession()
        async let schedule: Void = refreshSchedule()
        async let connections: Void = refreshConnections()
        async let interactions: Void = refreshInteractions()
        _ = await (live, session, schedule, connections, interactions)
    }

    private func every(_ interval: @escaping () -> Double, _ work: @escaping () async -> Void) async {
        while !Task.isCancelled {
            await work()
            try? await Task.sleep(for: .seconds(max(1, interval())))
        }
    }

    // MARK: Public feeds

    private func refreshLive() async {
        async let np = client.nowPlaying()
        async let st = client.state()
        do {
            let (n, s) = try await (np, st)
            nowPlaying = n
            state = s
            status = .ok
            lastUpdated = .now
        } catch is CancellationError {
        } catch let error as SubWaveError {
            status = error == .starting ? .restarting : .unreachable(error.message)
        } catch {
            status = .unreachable(error.localizedDescription)
        }
    }

    private func refreshSession() async {
        if let s = try? await client.session() { session = s }
    }

    private func refreshSchedule() async {
        if let s = try? await client.schedule() { schedule = s }
        // The slot countdown ticks locally between these.
        guard access.canPoll else { return }
        if let n = try? await client.nextChange() { nextChange = n }
    }

    // MARK: Admin feeds

    private func refreshConnections() async {
        guard access.canPoll else { return }
        do {
            connections = try await client.connections()
            connectionsError = nil
        } catch SubWaveError.http(status: 502) {
            connectionsError = "Couldn't reach Icecast admin (502). This isn't the same as nobody listening."
        } catch let error as SubWaveError where !error.isGate {
            connectionsError = error.message
        } catch {}
    }

    private func refreshInteractions() async {
        guard access.canPoll else { return }
        async let r = try? client.requests()
        async let l = try? client.likes(limit: 10)
        let (req, lik) = await (r, l)
        if let req { requests = req }
        if let lik { likes = lik }
    }

    private func refreshDebug() async {
        guard access.canPoll else { return }
        do {
            debug = try await client.debug()
            debugError = nil
        } catch let error as SubWaveError where !error.isGate {
            debugError = error.message
        } catch {}
    }
}
