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
    /// Listener sessions by country over the last hour (`/audience`, read scope).
    private(set) var audience: AudienceResponse?
    private(set) var seam: SeamRead?
    private(set) var lastUpdated: Date?

    /// Per-feed error text for admin panels (nil when fine or when the gate is closed).
    private(set) var connectionsError: String?
    private(set) var debugError: String?
    private(set) var seamError: String?
    /// The outcome of the last Shape press.
    private(set) var seamAskResult: (ok: Bool, text: String)?
    private(set) var isAsking = false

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
            group.addTask { @MainActor in await self.every({ self.seamPollSeconds }) { await self.refreshSeam() } }
        }
    }

    // MARK: Seams

    /// The track whose seams an ask can still change: the first upcoming row
    /// marked `takesAsk` (or just the next one on a station without asks ahead).
    var seamTarget: SeamItem? {
        guard let upcoming = seam?.upcoming else { return nil }
        if seam?.asksAhead == true { return upcoming.first { $0.takesAsk == true } }
        return upcoming.first.flatMap { $0.sent == true ? nil : $0 }
    }

    /// The track playing into `seamTarget`.
    var seamFrom: SeamItem? {
        guard let upcoming = seam?.upcoming, let target = seamTarget,
              let index = upcoming.firstIndex(where: { $0.id == target.id }) else { return nil }
        return index == 0 ? seam?.current : upcoming[index - 1]
    }

    /// 1 s within a minute of the next seam, 5 s otherwise.
    private var seamPollSeconds: Double {
        guard let next = seam?.upcoming?.first?.airsAtDate else { return 5 }
        return next.timeIntervalSinceNow < 60 ? 1 : 5
    }

    private func refreshSeam() async {
        guard access.canPoll(needing: .read) else { return }
        do {
            seam = try await client.seam()
            seamError = nil
        } catch let error as SubWaveError where !error.isGate {
            seamError = error.message
        } catch {}
    }

    /// Asks for a gesture on one side of `track`. `effect` nil clears the ask.
    func askSeam(track: SeamItem, effect: String?, side: SeamSide) async {
        guard let id = track.id, !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        do {
            _ = try await client.askSeam(expectId: id, effect: effect, side: side)
            let what = effect.map { $0 == "normal" ? "a plain crossfade" : $0.capitalized } ?? "no ask"
            seamAskResult = (true, effect == nil ? "Cleared the \(side.rawValue) ask." : "Asked for \(what) on the \(side.rawValue).")
        } catch SubWaveError.refused(status: 409, reason: let reason, message: let message) {
            seamAskResult = (false, Self.seamRefusal(reason) ?? message ?? "The station refused that ask.")
        } catch let error as SubWaveError {
            seamAskResult = (false, error.message)
        } catch {
            seamAskResult = (false, error.localizedDescription)
        }
        await refreshSeam()
    }

    private static func seamRefusal(_ reason: String?) -> String? {
        switch reason {
        case "track-changed": "The queue moved on before the ask landed. Try again on the new seam."
        case "handed-over": "That seam is already with the mixer, so it can't change now."
        case "switched-off": "That gesture is switched off in the station's transition settings."
        default: nil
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
        async let seam: Void = refreshSeam()
        _ = await (live, session, schedule, connections, interactions, seam)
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
        // Country counts need only `read`: aggregates, no addresses.
        if access.canPoll(needing: .read), let a = try? await client.audience(sinceMinutes: 60) {
            audience = a
        }
        // The per-connection list carries listener IPs, so it needs `admin`.
        guard access.canPoll(needing: .admin) else { return }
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
        let mayReadRequests = access.allows(.admin)
        async let r: RequestsResponse? = mayReadRequests ? (try? await client.requests()) : nil
        async let l = try? client.likes(limit: 10)
        let (req, lik) = await (r, l)
        if let req { requests = req }
        if let lik { likes = lik }
    }

    private func refreshDebug() async {
        guard access.canPoll(needing: .admin) else { return }
        do {
            debug = try await client.debug()
            debugError = nil
        } catch let error as SubWaveError where !error.isGate {
            debugError = error.message
        } catch {}
    }
}
