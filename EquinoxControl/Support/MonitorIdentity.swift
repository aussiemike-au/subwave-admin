import Foundation

/// Tags this install's stream connection so the Live tab can tell it apart
/// from real listeners. IPs can't do it: through the public URL every
/// connection reads as the proxy until PROXY_PROPOSAL Changes 2–3 land, so
/// the Monitor sends a User-Agent carrying a random per-install id instead.
nonisolated enum MonitorIdentity {
    static let installID: String = {
        let key = "monitorInstallID"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let fresh = String(UUID().uuidString.prefix(8)).lowercased()
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }()

    static var userAgent: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"
        return "EquinoxControl/\(version) (monitor; \(installID))"
    }

    /// True when a listener row is this install's Monitor.
    static func isOwnConnection(userAgent: String?) -> Bool {
        userAgent?.contains("monitor; \(installID)") == true
    }
}
