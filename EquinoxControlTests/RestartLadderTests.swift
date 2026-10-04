import Foundation
import Testing
@testable import EquinoxControl

/// The ladder against `DryRunStation`: nothing here touches the network.
@MainActor
struct RestartLadderTests {
    @Test func tiersMatchTheSpec() {
        #expect(LadderStep.refreshPlaylist.tier == 1)
        #expect(LadderStep.resetSubsonic.tier == 1)
        #expect(LadderStep.autoPick(on: false).tier == 1)
        #expect(LadderStep.autoLink(on: false).tier == 1)
        #expect(LadderStep.restartMixer.tier == 2)
        #expect(LadderStep.stopStream.tier == 3)
        #expect(LadderStep.startStream.tier == 3)
        #expect(LadderStep.stopStream.needsStrongConfirmation)
        #expect(!LadderStep.restartMixer.needsStrongConfirmation)
    }

    @Test func everyStepSaysWhatListenersHear() {
        let steps: [LadderStep] = [.refreshPlaylist, .resetSubsonic, .autoPick(on: true), .autoPick(on: false),
                                   .autoLink(on: true), .autoLink(on: false), .restartMixer, .stopStream, .startStream]
        for step in steps {
            #expect(!step.listenerImpact.isEmpty)
            #expect(step.route.hasPrefix("POST /"))
        }
        #expect(LadderStep.stopStream.listenerImpact.contains("Off air"))
    }

    @Test func togglesCallTheRightRoute() async throws {
        let station = DryRunStation()
        let detail = try await LadderStep.autoPick(on: false).perform(on: station)
        #expect(detail == "AI picking is off.")
        _ = try await LadderStep.autoLink(on: true).perform(on: station)
        #expect(await station.calls == ["autoPick false", "autoLink true"])
    }

    @Test func restartTreatsStartingAsComingBackThenRecovers() async throws {
        let station = DryRunStation(healthScript: [.failure(.starting), .success(HealthResponse(status: "starting")), .success(HealthResponse(status: "on-air"))])
        _ = try await LadderStep.restartMixer.perform(on: station)
        var seen: [RecoverySnapshot.Controller] = []
        let final = await RecoveryWatcher(station: station, interval: .milliseconds(1)).watch(expectsRecovery: true) { seen.append($0.controller) }
        #expect(seen == [.starting, .starting, .onAir])
        #expect(final?.isHealthy == true)
    }

    @Test func stopIsNotExpectedToRecover() async throws {
        let station = DryRunStation()
        _ = try await LadderStep.stopStream.perform(on: station)
        var polls = 0
        let final = await RecoveryWatcher(station: station, interval: .milliseconds(1)).watch(expectsRecovery: LadderStep.stopStream.expectsRecovery) { _ in polls += 1 }
        #expect(polls == 3)
        #expect(final?.streamOnline == false)
    }

    @Test func failuresAndSuccessesAreLogged() async throws {
        let defaults = try #require(UserDefaults(suiteName: "RestartLadderTests"))
        defaults.removePersistentDomain(forName: "RestartLadderTests")
        let log = ActionLog(defaults: defaults)
        log.record(.restartMixer, ok: true, detail: "Mixer restart requested.")
        log.record(.stopStream, ok: false, detail: "The server returned HTTP 500.")
        #expect(log.entries.map(\.action) == ["Stop broadcast", "Restart mixer"])
        #expect(ActionLog(defaults: defaults).entries.count == 2, "persists across launches")
    }

    @Test func failedActionThrowsServerMessage() async {
        let station = DryRunStation()
        await station.setFailNext(.http(status: 500))
        await #expect(throws: SubWaveError.http(status: 500)) {
            try await LadderStep.restartMixer.perform(on: station)
        }
    }

    @Test func debugFixturesDecode() throws {
        func fixture<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appending(path: "Fixtures").appending(path: name)
            return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
        }
        let debug = try fixture(DebugResponse.self, "debug.json")
        #expect(debug.tts?.fallback?.enabled == false)
        #expect(debug.tts?.spoken?.engine == "remote")
        #expect(debug.mounts?.list?.first?.live == true)
        #expect((debug.liquidsoapLog ?? "").split(separator: "\n").count > 50)
        #expect(debug.llm?.recentCalls?.first?.kind != nil)
        let system = try fixture(SystemResponse.self, "system.json")
        #expect(system.containers?.count == 7)
        let last = try fixture(DoctorLast.self, "doctor-last.json")
        #expect(last.report?.sections?.count == 10)
        #expect(try fixture(DoctorSummary.self, "doctor-summary.json").overall == "healthy")
    }
}
