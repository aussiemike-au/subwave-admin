import SwiftUI

@main
struct EquinoxControlApp: App {
    @State private var services = AppServices()

    var body: some Scene {
        WindowGroup {
            RootView(services: services)
                .environment(services.settings)
                .environment(services.access)
                .environment(services.lock)
                .environment(services.network)
                .environment(services.monitor)
                .environment(services.countries)
                .environment(services.setup)
                .preferredColorScheme(.dark)
                .tint(Brand.pink)
        }
    }
}

/// The app's long-lived objects, created once at launch.
final class AppServices {
    let settings = AppSettings()
    let access = AdminAccess()
    let lock = AppLock()
    let network = NetworkMonitor()
    let client: SubWaveClient
    let bridge: OpsBridgeClient
    let live: LiveModel
    let producer: ProducerModel
    let jingles: JingleCueModel
    let stats: StatsModel
    let debug: DebugModel
    let countries: CountryLookup
    let monitor: StreamMonitor
    let setup: SetupFlow

    init() {
        setup = SetupFlow(settings: settings)
        client = SubWaveClient(settings: settings, access: access)
        bridge = OpsBridgeClient(settings: settings)
        live = LiveModel(client: client, settings: settings, access: access)
        producer = ProducerModel(client: client)
        jingles = JingleCueModel(client: client)
        stats = StatsModel(client: client, access: access)
        debug = DebugModel(client: client, bridge: bridge, settings: settings, access: access)
        countries = CountryLookup(bridge: bridge, settings: settings)
        monitor = StreamMonitor(client: client, settings: settings)
    }
}
