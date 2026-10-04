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
    let live: LiveModel
    let producer: ProducerModel
    let stats: StatsModel
    let debug: DebugModel
    let monitor: StreamMonitor

    init() {
        client = SubWaveClient(settings: settings, access: access)
        live = LiveModel(client: client, settings: settings, access: access)
        producer = ProducerModel(client: client)
        stats = StatsModel(client: client)
        debug = DebugModel(client: client, settings: settings, access: access)
        monitor = StreamMonitor(client: client, settings: settings)
    }
}
