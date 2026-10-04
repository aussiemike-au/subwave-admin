import Foundation
import Observation

/// The Debug tab (spec §5.4): read-only panels plus the restart ladder, Tiers 1–3.
@Observable
final class DebugModel {
    private(set) var debug: DebugResponse?
    private(set) var system: SystemResponse?
    private(set) var state: StateResponse?
    private(set) var summary: DoctorSummary?
    private(set) var lastReport: DoctorReport?
    private(set) var navidrome: NavidromePing?
    private(set) var debugError: String?

    // Ops bridge (LAN-only; nil until configured or reachable)
    private(set) var bridgeContainers: BridgeContainersResponse?
    private(set) var runpod: RunPodHealth?
    private(set) var bridgeAudit: [BridgeAuditEntry] = []
    private(set) var bridgeError: String?

    // Ladder
    private(set) var running: LadderStep?
    private(set) var outcome: (step: LadderStep, ok: Bool, detail: String)?
    private(set) var recovery: RecoverySnapshot?
    private(set) var isWatching = false

    // Doctor
    private(set) var doctorRunning = false
    private(set) var doctorSections: [DoctorSection] = []
    private(set) var doctorError: String?

    let log: ActionLog

    @ObservationIgnored private let client: SubWaveClient
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let access: AdminAccess
    @ObservationIgnored private var station: any StationControl
    @ObservationIgnored private let bridgeClient: OpsBridgeClient
    @ObservationIgnored private var bridge: any BridgeControl

    init(client: SubWaveClient, bridge: OpsBridgeClient, settings: AppSettings, access: AdminAccess, log: ActionLog = ActionLog()) {
        self.client = client
        self.bridgeClient = bridge
        self.settings = settings
        self.access = access
        self.log = log
        station = client
        self.bridge = bridge
        #if DEBUG
        if Self.fixtureDir != nil {
            station = DryRunStation()
            self.bridge = DryRunBridge()
        }
        #endif
    }

    var bridgeConfigured: Bool {
        #if DEBUG
        if Self.fixtureDir != nil { return true }
        #endif
        return OpsBridgeClient.isConfigured(settings)
    }

    var clock: StationClock { StationClock(identifier: debug?.timezone ?? state?.timezone) }

    /// Live toggle states, from `/state` (public, cheap).
    var autoPick: Bool? { state?.autoPick ?? debug?.queue?.autoPick }
    var autoLink: Bool? { state?.autoLink }

    // MARK: Polling (only while the tab is visible)

    func run(debugAllowed: Bool) async {
        #if DEBUG
        if let dir = Self.fixtureDir { return loadFixtures(dir) }
        #endif
        bridgeStopped = false
        if lastReport == nil, let last = try? await client.doctorLast() { lastReport = last.report }
        await withDiscardingTaskGroup { group in
            if debugAllowed {
                group.addTask { @MainActor in
                    await self.every(max(AppSettings.minimumDebugPollSeconds, self.settings.debugPollSeconds)) { await self.refreshDebug() }
                }
            }
            group.addTask { @MainActor in await self.every(10) { self.state = (try? await self.client.state()) ?? self.state } }
            group.addTask { @MainActor in await self.every(15) { self.system = (try? await self.client.system()) ?? self.system } }
            group.addTask { @MainActor in
                await self.every(30) {
                    self.summary = (try? await self.client.doctorSummary()) ?? self.summary
                    self.navidrome = (try? await self.client.navidromePing()) ?? self.navidrome
                }
            }
            if self.bridgeConfigured {
                group.addTask { @MainActor in await self.every(15) { await self.refreshBridge() } }
                group.addTask { @MainActor in
                    await self.every(30) { self.runpod = (try? await self.bridgeClient.runpodHealth()) ?? self.runpod }
                }
            }
        }
    }

    /// Container state and the bridge's audit log. A rejected token stops this
    /// until the next visit, so failures never pile toward the bridge's lockout.
    private func refreshBridge() async {
        guard !bridgeStopped else { return }
        do {
            bridgeContainers = try await bridgeClient.containers()
            bridgeAudit = (try await bridgeClient.audit(limit: 10)).entries ?? []
            bridgeError = nil
        } catch let error as BridgeError {
            bridgeError = error.message
            if case .tokenRejected = error { bridgeStopped = true }
            if case .lockedOut = error { bridgeStopped = true }
        } catch {}
    }

    /// Set after a 401 or 429 from the bridge; cleared when the tab reopens.
    @ObservationIgnored private var bridgeStopped = false

    private func every(_ seconds: Double, _ work: () async -> Void) async {
        while !Task.isCancelled {
            await work()
            try? await Task.sleep(for: .seconds(seconds))
        }
    }

    private func refreshDebug() async {
        do {
            debug = try await client.debug()
            debugError = nil
        } catch let error as SubWaveError where !error.isGate {
            debugError = error.message
        } catch {}
    }

    // MARK: Ladder

    /// Runs one confirmed step, logs it, then watches the station recover.
    func perform(_ step: LadderStep) async {
        guard running == nil else { return }
        running = step
        outcome = nil
        recovery = nil
        defer { running = nil }

        do {
            let detail = try await step.perform(on: station, bridge: bridge)
            outcome = (step, true, detail)
            log.record(step, ok: true, detail: detail)
        } catch {
            let detail = PickNextFlow.describe(error)
            outcome = (step, false, detail)
            log.record(step, ok: false, detail: detail)
            return
        }

        isWatching = true
        defer { isWatching = false }
        let final = await RecoveryWatcher(station: station).watch(expectsRecovery: step.expectsRecovery) { snapshot in
            recovery = snapshot
        }
        if step.expectsRecovery, let final, !final.isHealthy {
            log.record(step, ok: false, detail: "Not healthy after 60 s: \(describe(final))")
        }
        state = (try? await client.state()) ?? state
        if step.needsBridge { await refreshBridge() }
    }

    func describe(_ s: RecoverySnapshot) -> String {
        let controller: String = switch s.controller {
        case .onAir: "controller on air"
        case .starting: "controller coming back"
        case .unreachable(let why): "controller unreachable (\(why))"
        }
        let stream = s.streamOnline.map { $0 ? "stream online" : "stream offline" } ?? "stream unknown"
        return "\(controller), \(stream)"
    }

    // MARK: Doctor

    /// Runs every check (a paid web search). Only from the confirmed Run Doctor button.
    func runDoctor() async {
        guard !doctorRunning else { return }
        doctorRunning = true
        doctorSections = []
        doctorError = nil
        defer { doctorRunning = false }
        #if DEBUG
        if Self.fixtureDir != nil {
            // Dry run: replay the captured report without touching the network.
            for section in lastReport?.sections ?? [] {
                try? await Task.sleep(for: .milliseconds(300))
                doctorSections.append(section)
            }
            return
        }
        #endif
        do {
            let report = try await client.runDoctor { section in
                await MainActor.run { self.doctorSections.append(section) }
            }
            lastReport = report
            summary = (try? await client.doctorSummary()) ?? summary
        } catch {
            doctorError = PickNextFlow.describe(error)
        }
    }

    // MARK: Fixtures

    #if DEBUG
    /// `-debugFixtures <dir>`: render from captured fixtures; actions become dry runs.
    static let fixtureDir = UserDefaults.standard.string(forKey: "debugFixtures")

    private func loadFixtures(_ dir: String) {
        func read<T: Decodable>(_ name: String) -> T? {
            (try? Data(contentsOf: URL(fileURLWithPath: dir).appending(path: name)))
                .flatMap { try? JSONDecoder().decode(T.self, from: $0) }
        }
        debug = read("debug.json")
        system = read("system.json")
        state = read("state.json")
        summary = read("doctor-summary.json")
        lastReport = (read("doctor-last.json") as DoctorLast?)?.report
        navidrome = NavidromePing(ok: true)
    }
    #endif
}
