import Foundation
import Observation

/// Loads the Stats tab (spec §5.3). One range scopes everything on the tab.
@Observable
final class StatsModel {
    enum Range: Int, CaseIterable, Identifiable {
        case hour = 60
        case day = 1440
        case week = 10_080
        case month = 43_200
        case sixtyDays = 86_400

        var id: Int { rawValue }

        var label: String {
            switch self {
            case .hour: "1 h"
            case .day: "24 h"
            case .week: "7 d"
            case .month: "30 d"
            case .sixtyDays: "60 d"
            }
        }

        /// `/listeners` keeps 7 days.
        var listenerMinutes: Int { min(rawValue, Range.week.rawValue) }
        var listenersTruncated: Bool { rawValue > Range.week.rawValue }

        /// Chart buckets, so the line has a few hundred points at most.
        var bucketSeconds: TimeInterval {
            switch self {
            case .hour: 60
            case .day: 300
            default: 3600
            }
        }

        /// Seven days of listener samples is about 10,000 rows, so long ranges refresh less.
        var refreshSeconds: Double { rawValue <= Range.day.rawValue ? 60 : 300 }
    }

    struct ListenerPoint: Identifiable, Hashable {
        var date: Date
        /// The highest count in the bucket.
        var count: Int
        var id: Date { date }
    }

    var range: Range = .day
    private(set) var listeners: ListenerHistory?
    private(set) var audience: AudienceResponse?
    private(set) var stats: StatsResponse?
    private(set) var connections: ConnectionsResponse?
    private(set) var likes: LikesResponse?
    private(set) var isLoading = false
    private(set) var errors: [String] = []
    private(set) var loadedRange: Range?
    private(set) var timezone: String?

    @ObservationIgnored private let client: SubWaveClient
    @ObservationIgnored private let access: AdminAccess

    init(client: SubWaveClient, access: AdminAccess) {
        self.client = client
        self.access = access
        #if DEBUG
        if let r = Range(rawValue: UserDefaults.standard.integer(forKey: "statsRange")) { range = r }
        #endif
    }

    var clock: StationClock { StationClock(identifier: timezone) }

    func run() async {
        while !Task.isCancelled {
            await load()
            try? await Task.sleep(for: .seconds(range.refreshSeconds))
        }
    }

    #if DEBUG
    /// `-statsFixtures <dir>`: render from captured fixtures (for simulator checks without credentials).
    static let fixtureDir = UserDefaults.standard.string(forKey: "statsFixtures")

    private func loadFixtures(_ dir: String) {
        func read<T: Decodable>(_ name: String) -> T? {
            (try? Data(contentsOf: URL(fileURLWithPath: dir).appending(path: name)))
                .flatMap { try? JSONDecoder().decode(T.self, from: $0) }
        }
        listeners = read(range.rawValue <= Range.hour.rawValue ? "listeners-60.json" : "listeners-1440.json")
        audience = read(range.rawValue <= Range.day.rawValue ? "audience-1440.json" : "audience-43200.json")
        stats = read("stats.json")
        connections = read("listeners-connections.json")
        likes = read("likes.json")
        timezone = "Australia/Melbourne"
        loadedRange = range
    }
    #endif

    /// Fetches everything for the current range. Earlier data stays on screen meanwhile.
    func load() async {
        #if DEBUG
        if let dir = Self.fixtureDir { return loadFixtures(dir) }
        #endif
        isLoading = true
        defer { isLoading = false }
        let range = self.range

        async let l = result { try await self.client.listenerHistory(sinceMinutes: range.listenerMinutes) }
        async let a = result { try await self.client.audience(sinceMinutes: range.rawValue) }
        async let s = result { try await self.client.stats() }
        // Listener IPs: admin only. A read-only token skips it rather than collect a 403.
        let mayReadConnections = access.allows(.admin)
        async let c = result { () async throws -> ConnectionsResponse? in
            mayReadConnections ? try await self.client.connections() : nil
        }
        async let k = result { try await self.client.likes(limit: 10) }
        async let np = try? client.nowPlaying()

        var problems: [String] = []
        func take<T>(_ r: Result<T, Error>, _ what: String, into set: (T) -> Void) {
            switch r {
            case .success(let v): set(v)
            case .failure(let e as SubWaveError) where e.isGate: break
            case .failure(let e): problems.append("\(what): \(PickNextFlow.describe(e))")
            }
        }
        take(await l, "Listeners") { listeners = $0 }
        take(await a, "Audience") { audience = $0 }
        take(await s, "Stats") { stats = $0 }
        take(await c, "Connections") { connections = $0 }
        take(await k, "Likes") { likes = $0 }
        if let n = await np { timezone = n.timezone }

        guard !Task.isCancelled else { return }
        errors = problems
        loadedRange = range
    }

    private func result<T>(_ work: () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    // MARK: Derived

    /// Listener samples bucketed to `range.bucketSeconds`, keeping each bucket's peak.
    var listenerSeries: [ListenerPoint] {
        Self.bucketPeaks(listeners?.samples ?? [], seconds: (loadedRange ?? range).bucketSeconds)
    }

    static func bucketPeaks(_ samples: [ListenerHistory.Sample], seconds bucket: TimeInterval) -> [ListenerPoint] {
        var peaks: [Date: Int] = [:]
        for sample in samples {
            guard let date = sample.t?.date, let count = sample.count else { continue }
            let key = Date(timeIntervalSince1970: (date.timeIntervalSince1970 / bucket).rounded(.down) * bucket)
            peaks[key] = max(peaks[key] ?? 0, count)
        }
        return peaks.map { ListenerPoint(date: $0.key, count: $0.value) }.sorted { $0.date < $1.date }
    }

    var listenerPeak: ListenerPoint? {
        listenerSeries.max { a, b in a.count < b.count || (a.count == b.count && a.date > b.date) }
    }
}
