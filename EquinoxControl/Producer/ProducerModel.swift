import Foundation
import Observation

/// State and actions for the Producer tab (spec §5.2).
@Observable
final class ProducerModel {
    enum Source: String, CaseIterable, Identifiable {
        case showPlaylist, soundsLike, recent, search

        var id: String { rawValue }
        var label: String {
            switch self {
            case .showPlaylist: "Show playlist"
            case .soundsLike: "Sounds like this"
            case .recent: "New"
            case .search: "Search"
            }
        }
    }

    static let candidateCount = 5

    private(set) var state: StateResponse?
    private(set) var nowPlaying: NowPlayingResponse?
    private(set) var schedule: ScheduleResponse?
    /// When the grid next changes (admin). Used to preview "until the schedule changes".
    private(set) var nextChange: NextChangeResponse?
    private(set) var loadError: String?

    // Pick next
    var source: Source = .showPlaylist
    var searchText = ""
    /// The playlist to draw from: the show's pinned one unless the user picks another.
    var chosenPlaylistID: String?
    private(set) var playlists: [PlaylistSummary] = []
    private(set) var candidates: [LibraryTrack] = []
    private(set) var isLoadingCandidates = false
    private(set) var candidateMessage: String?
    /// nil until checked; hidden unless `/similar-tracks` says `ok`.
    private(set) var soundsLikeUnavailable: String?
    private(set) var soundsLikeChecked = false

    @ObservationIgnored private var pool: [LibraryTrack] = []
    @ObservationIgnored private var searchOffset = 0
    @ObservationIgnored private let client: SubWaveClient

    init(client: SubWaveClient) {
        self.client = client
    }

    var clock: StationClock {
        StationClock(identifier: nowPlaying?.timezone ?? state?.timezone ?? schedule?.timezone)
    }

    var pinnedPlaylistID: String? { nowPlaying?.context?.activeShow?.playlistIds?.first }

    var activePlaylistID: String? { chosenPlaylistID ?? pinnedPlaylistID }

    var availableSources: [Source] {
        Source.allCases.filter { $0 != .soundsLike || (soundsLikeChecked && soundsLikeUnavailable == nil) }
    }

    // MARK: Station state

    func run() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(10))
        }
    }

    func refresh() async {
        async let st = client.state()
        async let np = client.nowPlaying()
        async let sc = client.schedule()
        do {
            (state, nowPlaying) = try await (st, np)
            loadError = nil
        } catch is CancellationError {
        } catch {
            loadError = PickNextFlow.describe(error)
        }
        if let s = try? await sc { schedule = s }
        // Admin and gated: throws without sending when the login isn't verified.
        if let n = try? await client.nextChange() { nextChange = n }
    }

    /// The current track and when it ends, when `/state` and `/now-playing` agree on it.
    var currentTrackEnd: (title: String?, endsAt: Date)? {
        guard let current = state?.current, let start = current.startedAt?.date,
              let track = nowPlaying?.nowPlaying, track.subsonicID == current.subsonicID,
              let duration = track.duration, duration > 0 else { return nil }
        return (track.title ?? current.title, start.addingTimeInterval(duration))
    }

    // MARK: Pick next

    /// Ids that shouldn't be offered: on air, queued, or played recently.
    private var excludedIDs: Set<String> {
        var ids = Set((state?.history ?? []).compactMap(\.subsonicID))
        ids.formUnion((state?.upcoming ?? []).compactMap(\.subsonicID))
        if let id = state?.current?.subsonicID { ids.insert(id) }
        return ids
    }

    func checkSoundsLike() async {
        guard !soundsLikeChecked, let id = state?.current?.subsonicID ?? nowPlaying?.nowPlaying?.subsonicID else { return }
        do {
            let r = try await client.similarTracks(to: id, limit: Self.candidateCount)
            soundsLikeUnavailable = r.reason == "ok" ? nil : (r.message ?? "Unavailable (\(r.reason ?? "unknown")).")
        } catch {
            soundsLikeUnavailable = PickNextFlow.describe(error)
        }
        soundsLikeChecked = true
    }

    func loadPlaylistsIfNeeded() async {
        guard playlists.isEmpty, let r = try? await client.playlists() else { return }
        playlists = (r.results ?? []).sorted { ($0.name ?? "") < ($1.name ?? "") }
    }

    /// Fetches a fresh candidate pool for the current source.
    func loadCandidates() async {
        isLoadingCandidates = true
        candidateMessage = nil
        defer { isLoadingCandidates = false }
        pool = []
        candidates = []
        searchOffset = 0

        do {
            switch source {
            case .showPlaylist:
                guard let id = activePlaylistID else {
                    candidateMessage = "This show has no pinned playlist. Choose one above."
                    return
                }
                pool = try await client.playlist(id: id).entries ?? []
            case .soundsLike:
                guard let id = state?.current?.subsonicID else { return }
                let r = try await client.similarTracks(to: id, limit: Self.candidateCount)
                guard r.reason == "ok" else {
                    candidateMessage = r.message
                    return
                }
                pool = r.results ?? []
            case .recent:
                pool = try await client.recent(limit: 30).results ?? []
            case .search:
                let q = searchText.trimmingCharacters(in: .whitespaces)
                guard !q.isEmpty else {
                    candidateMessage = "Type to search the library."
                    return
                }
                let r = try await client.search(q, limit: Self.candidateCount)
                pool = r.results ?? []
                searchOffset = r.hasMore == true ? Self.candidateCount : -1
            }
        } catch is CancellationError {
            return
        } catch {
            candidateMessage = PickNextFlow.describe(error)
            return
        }
        drawCandidates()
    }

    /// "Shuffle again": a new random five from the pool, or the next page of a search.
    func shuffle() async {
        if source == .search {
            guard searchOffset > 0 else {
                candidateMessage = "No more results."
                return
            }
            isLoadingCandidates = true
            defer { isLoadingCandidates = false }
            if let r = try? await client.search(searchText, limit: Self.candidateCount, offset: searchOffset) {
                pool = r.results ?? []
                searchOffset = r.hasMore == true ? searchOffset + Self.candidateCount : -1
            }
        }
        drawCandidates()
    }

    private func drawCandidates() {
        let excluded = excludedIDs
        let fresh = pool.filter { !excluded.contains($0.id) && !$0.id.isEmpty }
        let ordered = source == .search ? fresh : fresh.shuffled()
        candidates = Array(ordered.prefix(Self.candidateCount))
        if candidates.isEmpty, candidateMessage == nil {
            candidateMessage = pool.isEmpty ? "Nothing found." : "Everything here has played recently or is already queued."
        }
    }

    /// What plays after a skip, for confirmations.
    var afterSkipLine: String {
        if let next = state?.upcoming?.first {
            return "Next up: \(next.title ?? "—")\(next.artist.map { " · \($0)" } ?? "")."
        }
        return "Nothing is queued, so the DJ or the auto playlist fills the slot."
    }

    func pickNext(_ track: LibraryTrack, playNow: Bool) async -> PickNextResult {
        // Fresh queue, so nothing added since the last poll is missed.
        if let fresh = try? await client.state() { state = fresh }
        let result = await PickNextFlow(queue: client).run(pick: track, playNow: playNow, upcoming: state?.upcoming ?? [])
        if let final = result.finalState { state = final }
        return result
    }

    // MARK: Skip and takeover

    func skip() async -> Result<SkipResponse, SubWaveError> {
        let skipped = state?.current?.subsonicID
        do {
            let r = try await client.skip()
            // /state can lag the skip by a moment; wait for the current track to change.
            for _ in 0..<3 {
                await refresh()
                if state?.current?.subsonicID != skipped { break }
                try? await Task.sleep(for: .seconds(1.5))
            }
            return .success(r)
        } catch let error as SubWaveError {
            return .failure(error)
        } catch {
            return .failure(.transport(error.localizedDescription))
        }
    }

    func startTakeover(showId: String?, minutes: Int?) async -> Result<ScheduleOverride?, SubWaveError> {
        do {
            let r = try await client.startTakeover(showId: showId, minutes: minutes)
            await refresh()
            return .success(r.override)
        } catch let error as SubWaveError {
            return .failure(error)
        } catch {
            return .failure(.transport(error.localizedDescription))
        }
    }

    func endTakeover() async -> SubWaveError? {
        do {
            try await client.endTakeover()
            await refresh()
            return nil
        } catch let error as SubWaveError {
            return error
        } catch {
            return .transport(error.localizedDescription)
        }
    }

    // MARK: Lookups

    func persona(id: String?) -> Persona? {
        guard let id else { return nil }
        return schedule?.personas?.first { $0.id == id }
    }

    func showName(id: String?) -> String {
        guard let id else { return "Default programming" }
        return schedule?.shows?.first { $0.id == id }?.name ?? "Unknown show"
    }
}
