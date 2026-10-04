import Foundation
import Testing
@testable import EquinoxControl

/// Decodes the captured live responses in Fixtures/ (SUB/WAVE v1.16.0, 3 Oct 2026).
@MainActor
struct FixtureDecodingTests {
    private static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "Fixtures")

    private func decode<T: Decodable>(_ type: T.Type, _ file: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(contentsOf: Self.fixtures.appending(path: file)))
    }

    @Test func nowPlaying() throws {
        let r = try decode(NowPlayingResponse.self, "now-playing.json")
        #expect(r.nowPlaying?.title != nil)
        #expect(r.listeners?.current != nil)
        #expect(r.activeShow?.persona?.avatar?.hasPrefix("/persona-avatar/") == true)
        #expect(r.context?.activeShow?.playlistIds != nil)
        #expect(r.timezone == "Australia/Melbourne")
    }

    @Test func state() throws {
        let r = try decode(StateResponse.self, "state.json")
        #expect(r.current?.startedAt != nil)
        #expect(r.current?.source == .ai)
        #expect(r.history?.count == 50)
        let id = try #require(r.djLog?.first?.id)
        #expect(id.rounded() != id, "djLog ids are decimals")
    }

    @Test func sessionSeparatesOnAirFromPickReasoning() throws {
        let r = try decode(SessionResponse.self, "session.json")
        let messages = try #require(r.messages)
        #expect(messages.filter(\.isOnAir).allSatisfy { $0.role == "segment" || $0.meta?["say"] != nil })
        #expect(messages.contains { $0.role == "dj" && !$0.isOnAir })
        #expect(messages.first(where: \.isOnAir)?.speaker == "Tom")
    }

    @Test func scheduleAndNextChange() throws {
        let s = try decode(ScheduleResponse.self, "schedule.json")
        #expect(s.shows?.isEmpty == false)
        #expect(s.override == nil)
        let n = try decode(NextChangeResponse.self, "schedule-next-change.json")
        #expect(n.expiresAt != nil)
        #expect(n.source == "schedule")
    }

    @Test func overrideWithDefaultProgramming() throws {
        let json = #"{"override":{"showId":null,"startedAt":1791030515481,"expiresAt":1791034115481}}"#
        let s = try JSONDecoder().decode(ScheduleResponse.self, from: Data(json.utf8))
        #expect(s.override != nil)
        #expect(s.override?.showId == nil)
        #expect(s.override?.expiresAt?.date == Date(timeIntervalSince1970: 1_791_034_115.481))
    }

    @Test func adminFeeds() throws {
        let debug = try decode(DebugResponse.self, "debug.json")
        #expect(debug.queue?.current?.intent != nil)
        let requests = try decode(RequestsResponse.self, "requests.json")
        #expect(requests.requests?.count == 50)
        let likes = try decode(LikesResponse.self, "likes.json")
        #expect(likes.totals?.total != nil)
        let connections = try decode(ConnectionsResponse.self, "listeners-connections.json")
        #expect(connections.count == 0)
        #expect(try decode(HealthResponse.self, "health.json").status == "on-air")
    }

    @Test func settingsProbeReadsPausePolicy() throws {
        let probe = try decode(SettingsProbe.self, "settings.json")
        #expect(probe.values?.llm?.pauseWhenEmpty == true)
        #expect(probe.values?.stream?.idleWhenEmpty == false)
    }

    @Test func statsFeeds() throws {
        let listeners = try decode(ListenerHistory.self, "listeners-1440.json")
        #expect(listeners.samples?.count == 1441)
        let audience = try decode(AudienceResponse.self, "audience-43200.json")
        #expect(audience.sessions == 178)
        #expect(audience.countries?.first?.country == "US")
        #expect(audience.days?.count == 31)
        let stats = try decode(StatsResponse.self, "stats.json")
        #expect(stats.llm?.agentTimeoutMs == 45000)
        #expect(stats.tts?.byEngine?.map(\.engine) == ["remote", "cloud"])
        #expect(stats.requests?.byPath?.first?.path == "agent")
    }

    @Test func listenerBucketsKeepThePeak() throws {
        let listeners = try decode(ListenerHistory.self, "listeners-1440.json")
        let points = StatsModel.bucketPeaks(listeners.samples ?? [], seconds: 300)
        #expect(points.count <= 290)
        #expect(points.map(\.count).max() == listeners.samples?.compactMap(\.count).max())
        #expect(points == points.sorted { $0.date < $1.date })
    }

    @Test func unknownSourceIsKept() throws {
        let json = #"{"subsonic_id":"x","source":"brand-new-kind"}"#
        let item = try JSONDecoder().decode(QueueItem.self, from: Data(json.utf8))
        #expect(item.source == .other("brand-new-kind"))
    }

    @Test func proxyHopsAreHidden() {
        #expect(ListenerDisplay.address("172.21.0.1") == "via proxy")
        #expect(ListenerDisplay.address("192.168.2.72") == "via proxy")
        #expect(ListenerDisplay.address("203.0.113.9") == "203.0.113.9")
    }
}
