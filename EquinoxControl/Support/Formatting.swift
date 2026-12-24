import Foundation

/// Formats times in the station's timezone (from the payload), never the phone's.
nonisolated struct StationClock {
    static let fallbackZone = TimeZone(identifier: "Australia/Melbourne") ?? .current

    var timeZone: TimeZone

    init(identifier: String?) {
        timeZone = identifier.flatMap(TimeZone.init(identifier:)) ?? Self.fallbackZone
    }

    func time(_ date: Date?) -> String {
        guard let date else { return "—" }
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// "Sat 10:35 pm" for anything not from today (station time).
    func dayAndTime(_ date: Date?) -> String {
        guard let date else { return "—" }
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        if calendar.isDateInToday(date) { return time(date) }
        var style = Date.FormatStyle().weekday(.abbreviated).hour().minute()
        style.timeZone = timeZone
        return date.formatted(style)
    }
}

nonisolated enum Durations {
    /// "4:07", or "1:02:33" past an hour.
    static func clock(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "—:—" }
        let s = Int(seconds.rounded(.down))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, sec)
            : String(format: "%d:%02d", m, sec)
    }

    /// "1 h 24 min", "12 min", "45 s".
    static func short(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s < 60 { return "\(s) s" }
        let m = s / 60
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}

nonisolated enum ListenerDisplay {
    /// A short device/app label parsed from a stream client's user agent.
    static func device(from userAgent: String?) -> String {
        guard let ua = userAgent, !ua.isEmpty else { return "Unknown client" }
        let lower = ua.lowercased()

        let platform: String? =
            if lower.contains("iphone") { "iPhone" }
            else if lower.contains("ipad") { "iPad" }
            else if lower.contains("android") { "Android" }
            else if lower.contains("macintosh") || lower.contains("mac os x") { "Mac" }
            else if lower.contains("windows") { "Windows" }
            else if lower.contains("cros") { "ChromeOS" }
            else if lower.contains("linux") { "Linux" }
            else { nil }

        let client: String? =
            if lower.contains("equinoxcontrol") { "SubWave Admin app" }
            else if lower.contains("subwave") || lower.contains("sub-wave") { "Sub Wave app" }
            else if lower.contains("applecoremedia") { "Apple audio" }
            else if lower.contains("vlc") { "VLC" }
            else if lower.contains("lavf") || lower.contains("ffmpeg") { "FFmpeg" }
            else if lower.contains("curl") { "curl" }
            else if lower.contains("edg/") { "Edge" }
            else if lower.contains("firefox") { "Firefox" }
            else if lower.contains("chrome") { "Chrome" }
            else if lower.contains("safari") { "Safari" }
            else { nil }

        switch (client, platform) {
        case let (c?, p?): return "\(c) on \(p)"
        case let (c?, nil): return c
        case let (nil, p?): return p
        default: return String(ua.prefix(40))
        }
    }

    /// The address to show for a connection. Private and Docker addresses are the
    /// proxy hop (see docs/PROXY_PROPOSAL.md Changes 2–3), not the listener.
    static func address(_ ip: String?) -> String {
        guard let ip, !ip.isEmpty else { return "—" }
        return isProxyHop(ip) ? "via proxy" : ip
    }

    static func isProxyHop(_ ip: String) -> Bool {
        let v6 = ip.lowercased()
        if v6 == "::1" || v6.hasPrefix("fc") || v6.hasPrefix("fd") || v6.hasPrefix("fe80") { return true }
        let octets = ip.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (127, _), (192, 168): return true
        case (172, 16...31): return true
        default: return false
        }
    }
}
