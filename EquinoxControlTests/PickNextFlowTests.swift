import Foundation
import Testing
@testable import EquinoxControl

/// A scripted queue standing in for the station.
private actor FakeQueue: QueueControl {
    var removeOutcomes: [String: Result<QueueRemoveOutcome, SubWaveError>] = [:]
    var queueFailure: SubWaveError?
    var queueFailsForIDs: Set<String> = []
    var skipResponse = SkipResponse(ok: true, pending: false, committed: true)
    private(set) var calls: [String] = []
    private(set) var queued: [String] = []

    init(removeOutcomes: [String: Result<QueueRemoveOutcome, SubWaveError>] = [:], queueFailure: SubWaveError? = nil) {
        self.removeOutcomes = removeOutcomes
        self.queueFailure = queueFailure
    }

    func removeFromQueue(subsonicID: String) async throws -> QueueRemoveOutcome {
        calls.append("remove \(subsonicID)")
        return try (removeOutcomes[subsonicID] ?? .success(.removed)).get()
    }

    func queueTrack(_ track: LibraryTrack) async throws -> QueueTrackResponse {
        calls.append("queue \(track.id)")
        if let queueFailure, track.id == "pick" { throw queueFailure }
        queued.append(track.id)
        return QueueTrackResponse(ok: true, queuePosition: queued.count)
    }

    func skip() async throws -> SkipResponse {
        calls.append("skip")
        return skipResponse
    }

    func state() async throws -> StateResponse {
        StateResponse(upcoming: queued.map { QueueItem(subsonicID: $0, title: $0) })
    }
}

private func item(_ id: String, sent: Bool = false) -> QueueItem {
    QueueItem(subsonicID: id, title: "Title \(id)", artist: "Artist", sent: sent)
}

private let pick = LibraryTrack(raw: ["id": .string("pick"), "title": .string("The Pick"), "durationSec": .number(300)])

@MainActor
struct PickNextFlowTests {
    @Test func playNextClearsEveryUpcomingItemIncludingSent() async {
        let queue = FakeQueue()
        let result = await PickNextFlow(queue: queue).run(pick: pick, playNow: false, upcoming: [item("a", sent: true), item("b")])
        #expect(result.succeeded)
        #expect(await queue.calls == ["remove a", "remove b", "queue pick"])
        #expect(result.cleared.map(\.subsonicID) == ["a", "b"])
        #expect(result.pickPosition == 0)
    }

    @Test func lockedInItemIsReportedAndNotTreatedAsFailure() async {
        let queue = FakeQueue(removeOutcomes: ["a": .success(.alreadyPlaying), "b": .success(.notQueued)])
        let result = await PickNextFlow(queue: queue).run(pick: pick, playNow: false, upcoming: [item("a", sent: true), item("b")])
        #expect(result.succeeded)
        #expect(result.lockedIn.map(\.subsonicID) == ["a"])
        #expect(result.cleared.isEmpty)
    }

    @Test func playNowSkipsAfterQueueing() async {
        let queue = FakeQueue()
        let result = await PickNextFlow(queue: queue).run(pick: pick, playNow: true, upcoming: [])
        #expect(await queue.calls == ["queue pick", "skip"])
        #expect(result.skip?.autoPlaylistMayFill == false)
    }

    @Test func failedQueueRestoresRemovedItems() async {
        let queue = FakeQueue(queueFailure: .refused(status: 409, reason: nil, message: "track is on the never-play blocklist"))
        let result = await PickNextFlow(queue: queue).run(pick: pick, playNow: true, upcoming: [item("a"), item("b")])
        #expect(!result.succeeded)
        #expect(result.failure?.contains("blocklist") == true)
        #expect(result.restored.map(\.subsonicID) == ["a", "b"])
        #expect(await queue.calls == ["remove a", "remove b", "queue pick", "queue a", "queue b"])
    }

    @Test func removalErrorStopsAndRestores() async {
        let queue = FakeQueue(removeOutcomes: ["b": .failure(.http(status: 502))])
        let result = await PickNextFlow(queue: queue).run(pick: pick, playNow: false, upcoming: [item("a"), item("b"), item("c")])
        #expect(!result.succeeded)
        #expect(result.restored.map(\.subsonicID) == ["a"])
        #expect(await queue.calls == ["remove a", "remove b", "queue a"])
    }

    @Test func playlistRowsMapDurationSec() throws {
        let entries = try JSONDecoder().decode(PlaylistResponse.self, from: Data(contentsOf: fixture("playlist.json"))).entries ?? []
        let first = try #require(entries.first)
        #expect(first.raw["duration"] == nil)
        #expect(first.queueBody["duration"] == first.raw["durationSec"])
        #expect(first.duration != nil)
    }

    @Test func searchRowsPassThroughUnchanged() throws {
        let results = try JSONDecoder().decode(LibraryResults.self, from: Data(contentsOf: fixture("dj-search.json"))).results ?? []
        let first = try #require(results.first)
        #expect(first.queueBody == first.raw)
        #expect(!first.isBlocked)
    }

    @Test func similarTracksFixtureIsUnavailable() throws {
        let r = try JSONDecoder().decode(SimilarTracksResponse.self, from: Data(contentsOf: fixture("similar-tracks.json")))
        #expect(r.reason == "no-audio-index")
    }

    @Test func ownMonitorConnectionIsRecognised() {
        #expect(MonitorIdentity.isOwnConnection(userAgent: MonitorIdentity.userAgent))
        #expect(!MonitorIdentity.isOwnConnection(userAgent: "AppleCoreMedia/1.0.0.23A (iPhone; U; CPU OS 18_0 like Mac OS X)"))
        #expect(ListenerDisplay.device(from: MonitorIdentity.userAgent) == "SubWave Admin app")
    }

    private func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Fixtures").appending(path: name)
    }
}

struct TakeoverTimingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func longTrackOverrunsTakeover() {
        // The screenshot: 30 min left on the takeover, 1:35:46 left on the track.
        let over = TakeoverTiming.overrun(trackEndsAt: now.addingTimeInterval(5746), takeoverEndsAt: now.addingTimeInterval(1800))
        #expect(over == 3946)
    }

    @Test func endingWithinToleranceIsNotAnOverrun() {
        #expect(TakeoverTiming.overrun(trackEndsAt: now.addingTimeInterval(1850), takeoverEndsAt: now.addingTimeInterval(1800)) == nil)
    }

    @Test func shortRemainderStartsOnTime() {
        #expect(TakeoverTiming.start(now: now, trackEndsAt: now.addingTimeInterval(45), expiresAt: now.addingTimeInterval(3600)) == .onTime)
    }

    @Test func longTrackDelaysAndShortensTakeover() {
        let start = TakeoverTiming.start(now: now, trackEndsAt: now.addingTimeInterval(2400), expiresAt: now.addingTimeInterval(3600))
        #expect(start == .delayed(startsAt: now.addingTimeInterval(2400), airtime: 1200))
    }

    @Test func trackOutlastingWindowMeansNeverAirs() {
        let start = TakeoverTiming.start(now: now, trackEndsAt: now.addingTimeInterval(5746), expiresAt: now.addingTimeInterval(1800))
        #expect(start == .neverAirs(trackEndsAt: now.addingTimeInterval(5746)))
    }
}
