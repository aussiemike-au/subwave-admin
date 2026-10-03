import Foundation

// Admin (HTTP Basic) routes used by the Live tab. See docs/API_MAP.md §1.

// MARK: - GET /schedule/next-change

nonisolated struct NextChangeResponse: Codable, Sendable {
    var minutes: Int?
    var expiresAt: Timestamp?
    var nextChangeAt: Timestamp?
    /// `schedule | maximum | ceiling`
    var source: String?
}

// MARK: - GET /debug (only the parts the why-panel reads)

nonisolated struct DebugResponse: Codable, Sendable {
    var queue: DebugQueue?
    var timezone: String?
}

nonisolated struct DebugQueue: Codable, Sendable {
    var current: Current?
    /// No ids here: match to `/state.upcoming` by position.
    var upcoming: [Upcoming]?
    var autoPick: Bool?
    var pickerBusy: Bool?

    nonisolated struct Current: Codable, Sendable {
        var title: String?
        var artist: String?
        var album: String?
        var requestedBy: String?
        var source: TrackSource?
        var intent: String?
        var introScript: String?
    }

    nonisolated struct Upcoming: Codable, Sendable {
        var title: String?
        var artist: String?
        var requestedBy: String?
        var aiPicked: Bool?
    }
}

// MARK: - GET /requests

nonisolated struct RequestsResponse: Codable, Sendable {
    var requests: [ListenerRequest]?
}

nonisolated struct ListenerRequest: Codable, Sendable, Hashable, Identifiable {
    var t: Timestamp?
    var id: String?
    var requester: String?
    var text: String?
    /// `pending | resolved | failed`
    var status: String?
    /// How it was handled: `agent`, `cascade`, `more-like-this`, …
    var path: String?
    var track: Track?
    var ack: String?
    var message: String?

    nonisolated struct Track: Codable, Sendable, Hashable {
        var id: String?
        var title: String?
        var artist: String?
    }
}

// MARK: - GET /likes

nonisolated struct LikesResponse: Codable, Sendable {
    var totals: Totals?
    var top: [TopLike]?
    var recent: [RecentLike]?

    nonisolated struct Totals: Codable, Sendable {
        var total: Int?
        var songs: Int?
    }

    nonisolated struct TopLike: Codable, Sendable, Hashable {
        var track: Track?
        var count: Int?
        var lastLikedAt: Timestamp?
    }

    nonisolated struct Track: Codable, Sendable, Hashable {
        var id: String?
        var title: String?
        var artist: String?
        var album: String?
    }

    nonisolated struct RecentLike: Codable, Sendable, Hashable {
        var songId: String?
        var title: String?
        var artist: String?
        var album: String?
        var likedAt: Timestamp?
        var listener: String?
    }
}

// MARK: - GET /listeners/connections

nonisolated struct ConnectionsResponse: Codable, Sendable {
    var count: Int?
    var connections: [ListenerConnection]?
    /// Describes only what Icecast trusts.
    var trustedProxies: TrustedProxies?

    nonisolated struct TrustedProxies: Codable, Sendable {
        var known: Bool?
        var count: Int?
        var source: String?
        var proxies: [String]?
    }
}

nonisolated struct ListenerConnection: Codable, Sendable, Hashable {
    var ip: String?
    var mount: String?
    var userAgent: String?
    var connectedSeconds: Double?
    var connections: Int?
}

// MARK: - GET /settings (credential check only, never polled)

/// The few station policies the app reads from the one-off credential check.
nonisolated struct SettingsProbe: Codable, Sendable {
    var values: Values?

    nonisolated struct Values: Codable, Sendable {
        var llm: LLM?
        var stream: Stream?
    }

    nonisolated struct LLM: Codable, Sendable {
        /// Stop DJ LLM work (picks, links, requests) while Icecast reports 0 listeners.
        var pauseWhenEmpty: Bool?
    }

    nonisolated struct Stream: Codable, Sendable {
        /// Pause the programme entirely (sets `/state.streamIdle`) after `idleAfterMinutes` empty.
        var idleWhenEmpty: Bool?
        var idleAfterMinutes: Double?
    }
}
