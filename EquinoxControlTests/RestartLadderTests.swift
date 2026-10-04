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

    @Test func bridgeTiersNeedTheBridge() async {
        #expect(LadderStep.restartTTSAdapter.tier == 4)
        #expect(LadderStep.restartController.tier == 4)
        #expect(LadderStep.restartBroadcastContainer.tier == 5)
        #expect(LadderStep.restartStack.tier == 5)
        #expect(LadderStep.restartStack.needsStrongConfirmation)
        #expect(LadderStep.restartController.container == "sub-wave-controller")
        await #expect(throws: BridgeError.notConfigured) {
            try await LadderStep.restartController.perform(on: DryRunStation(), bridge: nil)
        }
    }

    @Test func bridgeRestartGoesToTheBridgeNotTheStation() async throws {
        let station = DryRunStation()
        let bridge = DryRunBridge()
        let detail = try await LadderStep.restartTTSAdapter.perform(on: station, bridge: bridge)
        #expect(detail.contains("subwave-tts-adapter restarted and healthy"))
        #expect(await bridge.calls == ["restart subwave-tts-adapter"])
        #expect(await station.calls.isEmpty)
    }

    @Test func unhealthyBridgeRestartIsAFailure() async {
        let bridge = DryRunBridge(failing: ["sub-wave-broadcast"])
        await #expect(throws: BridgeError.self) {
            try await LadderStep.restartBroadcastContainer.perform(on: DryRunStation(), bridge: bridge)
        }
    }

    @Test func stackRestartReportsWhereItStopped() async {
        let bridge = DryRunBridge(failing: ["sub-wave-caddy"])
        do {
            _ = try await LadderStep.restartStack.perform(on: DryRunStation(), bridge: bridge)
            Issue.record("expected a failure")
        } catch let error as BridgeError {
            #expect(error.message.contains("sub-wave-caddy"))
        } catch {
            Issue.record("unexpected \(error)")
        }
    }

    @Test func pastedTokensAreCleanedUp() {
        let token = String(repeating: "a", count: 64)
        #expect(OpsBridgeClient.normalizeToken(token) == token)
        #expect(OpsBridgeClient.normalizeToken(" \(token)\n") == token)
        #expect(OpsBridgeClient.normalizeToken("\t\(token) \r\n") == token)
        #expect(OpsBridgeClient.normalizeToken("abc def") == nil)
        #expect(OpsBridgeClient.normalizeToken("  \n ") == nil)
        #expect(OpsBridgeClient.normalizeToken("") == nil)
    }

    @Test func bridgeContractFixturesDecode() throws {
        func fixture<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appending(path: "Fixtures").appending(path: name)
            return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
        }
        let containers = try fixture(BridgeContainersResponse.self, "bridge-containers.json")
        #expect(containers.containers?.count == 7)
        #expect(containers.containers?.first { $0.name == "sub-wave-analyzer" }?.state == "missing")
        #expect(containers.containers?.first { $0.name == "sub-wave-controller" }?.health == "healthy")
        #expect(containers.station == "on-air")
        #expect(try fixture(BridgeRestartResult.self, "bridge-restart.json").ok == true)
        let stack = try fixture(BridgeStackResult.self, "bridge-stack.json")
        #expect(stack.steps?.map(\.name) == ["sub-wave-controller", "sub-wave-broadcast", "sub-wave-caddy", "sub-wave-web"])
        #expect(try fixture(RunPodHealth.self, "bridge-runpod-unconfigured.json").ok == false)
        let geo = try fixture(GeoIPResponse.self, "bridge-geoip.json")
        #expect(geo.countries?["1.1.1.1"] == "AU")
        #expect(geo.countries?["172.21.0.1"] == .some(nil))
        let audit = try fixture(BridgeAuditResponse.self, "bridge-audit.json")
        #expect(audit.entries?.isEmpty == false)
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
