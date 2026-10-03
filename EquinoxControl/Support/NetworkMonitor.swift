import Network
import Observation

/// Tracks whether the current path is cellular or another expensive link, so
/// heavy routes like `/debug` (~1.2 MB per call) can stay off it.
@Observable
final class NetworkMonitor {
    private(set) var isExpensive = false
    private(set) var isConnected = true

    @ObservationIgnored private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            MainActor.assumeIsolated {
                self?.isExpensive = path.isExpensive
                self?.isConnected = path.status == .satisfied
            }
        }
        // Deliver on main so the handler can touch observable state directly.
        monitor.start(queue: .main)
    }

    deinit {
        monitor.cancel()
    }
}
