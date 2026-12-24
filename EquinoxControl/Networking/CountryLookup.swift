import Foundation
import Observation

/// Country codes for listener IPs, from the ops bridge's offline DB-IP lookup.
/// Only real public addresses are asked about: proxy hops (everything today,
/// until PROXY_PROPOSAL Changes 2–3 land) are skipped, so this sends nothing
/// until there's something worth looking up. Results are cached for the session.
@Observable
final class CountryLookup {
    private(set) var countries: [String: String] = [:]

    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private let bridge: OpsBridgeClient
    @ObservationIgnored private let settings: AppSettings

    init(bridge: OpsBridgeClient, settings: AppSettings) {
        self.bridge = bridge
        self.settings = settings
    }

    /// DB-IP's licence (CC BY 4.0) asks for this wherever its data is shown.
    static let attribution = "IP geolocation by DB-IP (db-ip.com)"

    func country(for ip: String?) -> String? {
        ip.flatMap { countries[$0] }
    }

    func resolve(_ ips: [String?]) async {
        guard OpsBridgeClient.isConfigured(settings) else { return }
        let fresh = Set(ips.compactMap { $0 }.filter { !ListenerDisplay.isProxyHop($0) }).subtracting(asked)
        guard !fresh.isEmpty else { return }
        asked.formUnion(fresh)
        guard let response = try? await bridge.geoip(Array(fresh)) else {
            asked.subtract(fresh)
            return
        }
        for (ip, code) in response.countries ?? [:] {
            if let code { countries[ip] = code }
        }
    }

    /// "🇦🇺"
    nonisolated static func flag(_ code: String) -> String {
        code.uppercased().unicodeScalars.compactMap { UnicodeScalar(127_397 + $0.value) }.map(String.init).joined()
    }

    /// "🇦🇺 AU"
    nonisolated static func label(_ code: String) -> String {
        "\(flag(code)) \(code.uppercased())"
    }
}
