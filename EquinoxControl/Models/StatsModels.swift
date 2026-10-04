import Foundation

// Stats routes (all admin). See docs/API_MAP.md §3.

/// `GET /listeners?sinceMinutes=` (5 min to 7 days; one sample a minute).
nonisolated struct ListenerHistory: Codable, Sendable {
    var current: Int?
    var sinceMinutes: Int?
    var samples: [Sample]?

    nonisolated struct Sample: Codable, Sendable, Hashable {
        var t: Timestamp?
        var count: Int?
    }
}

/// `GET /audience?sinceMinutes=` (60 min to 90 days, but only 60 days are kept).
/// From `POST /beacon` only: Sub Wave's own player and apps.
nonisolated struct AudienceResponse: Codable, Sendable {
    var sinceMinutes: Int?
    var sessions: Int?
    var referrers: [Referrer]?
    var countries: [Country]?
    var paths: [PathCount]?
    /// UTC days.
    var days: [Day]?

    nonisolated struct Referrer: Codable, Sendable, Hashable {
        var source: String?
        var count: Int?
    }

    nonisolated struct Country: Codable, Sendable, Hashable {
        /// ISO 3166-1 alpha-2.
        var country: String?
        var count: Int?
    }

    nonisolated struct PathCount: Codable, Sendable, Hashable {
        var path: String?
        var count: Int?
    }

    nonisolated struct Day: Codable, Sendable, Hashable {
        /// `YYYY-MM-DD`, UTC.
        var date: String?
        var sessions: Int?
    }
}

/// `GET /stats`. LLM and TTS are rolling windows of the last 120 calls since the
/// controller booted; `requests` and `llm.budget` survive restarts.
nonisolated struct StatsResponse: Codable, Sendable {
    var t: Timestamp?
    var llm: LLM?
    var tts: TTS?
    var requests: Requests?

    nonisolated struct Latency: Codable, Sendable {
        var avg: Double?
        var p50: Double?
        var p95: Double?
        var max: Double?
    }

    nonisolated struct LLM: Codable, Sendable {
        var window: Int?
        var count: Int?
        var ok: Int?
        var failed: Int?
        var successRate: Double?
        var latency: Latency?
        var tokens: Tokens?
        var byKind: [Kind]?
        var activeModel: String?
        var agentTimeoutMs: Double?
        var budget: Budget?

        nonisolated struct Tokens: Codable, Sendable {
            var input: Int?
            var output: Int?
            var total: Int?
        }

        nonisolated struct Kind: Codable, Sendable, Hashable {
            var kind: String?
            var count: Int?
            var ok: Int?
            var avgMs: Double?
            var tokens: Int?
        }

        /// A per-UTC-day token tally.
        nonisolated struct Budget: Codable, Sendable {
            var enabled: Bool?
            /// Tokens per UTC day; 0 = unlimited.
            var cap: Int?
            var softPct: Double?
            var usedToday: Int?
            var remaining: Int?
            var mode: String?
        }
    }

    nonisolated struct TTS: Codable, Sendable {
        var window: Int?
        var count: Int?
        var ok: Int?
        var failed: Int?
        var fellBack: Int?
        var fallbackRate: Double?
        var latency: Latency?
        var byEngine: [Engine]?

        nonisolated struct Engine: Codable, Sendable, Hashable {
            /// `remote` = RunPod via the TTS adapter, `cloud` = ElevenLabs, `piper` = local.
            var engine: String?
            var count: Int?
            var ok: Int?
            var avgMs: Double?
        }
    }

    nonisolated struct Requests: Codable, Sendable {
        var window: Int?
        var count: Int?
        var resolved: Int?
        var failed: Int?
        var successRate: Double?
        var latency: Latency?
        var byPath: [Path]?

        nonisolated struct Path: Codable, Sendable, Hashable {
            var path: String?
            var count: Int?
            var ok: Int?
        }
    }
}
