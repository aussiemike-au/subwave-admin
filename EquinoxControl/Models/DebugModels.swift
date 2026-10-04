import Foundation

// Debug-tab routes (all admin). See docs/API_MAP.md §4.

// MARK: - GET /debug

/// The web Debug page's payload. About 1.2 MB live, mostly `llm.recentCalls`
/// prompts, which are skipped here (only their small fields are decoded).
nonisolated struct DebugResponse: Codable, Sendable {
    var t: Timestamp?
    var timezone: String?
    /// Liquidsoap's own view of what's playing.
    var nowPlaying: LiquidsoapNowPlaying?
    var queue: DebugQueue?
    var icecast: Icecast?
    var mounts: Mounts?
    /// The last 100 lines, newline-separated.
    var liquidsoapLog: String?
    var llm: LLM?
    var tts: TTS?
    var library: Library?
    var subsonic: Subsonic?
    var context: Context?
    var session: Session?
    var boundaryHandoff: JSONValue?

    nonisolated struct LiquidsoapNowPlaying: Codable, Sendable {
        var title: String?
        var artist: String?
        var album: String?
        var subsonicID: String?
        /// Epoch seconds.
        var timestamp: Double?

        enum CodingKeys: String, CodingKey {
            case subsonicID = "subsonic_id"
            case title, artist, album, timestamp
        }
    }

    nonisolated struct Icecast: Codable, Sendable {
        var title: String?
        var bitrate: Int?
        var listeners: Int?
        var listenerPeak: Int?
        var mount: String?

        enum CodingKeys: String, CodingKey {
            case listenerPeak = "listener_peak"
            case title, bitrate, listeners, mount
        }
    }

    nonisolated struct Mounts: Codable, Sendable {
        var list: [Mount]?

        nonisolated struct Mount: Codable, Sendable, Hashable {
            var path: String?
            var codec: String?
            var configured: Bool?
            var live: Bool?
            var bitrate: Int?
            var listeners: Int?
            var sampleRate: Int?
            var channels: Int?
        }
    }

    nonisolated struct LLM: Codable, Sendable {
        var provider: String?
        var activeModel: String?
        var budget: StatsResponse.LLM.Budget?
        var voice: Toggle?
        var clock: Toggle?
        var talkAir: TalkAir?
        var jingleRotate: JingleRotate?
        var handover: Handover?
        var recentCalls: [Call]?

        nonisolated struct Toggle: Codable, Sendable { var enabled: Bool? }
        nonisolated struct TalkAir: Codable, Sendable { var onlyBetweenTracks: Bool? }
        nonisolated struct Handover: Codable, Sendable { var offsetMinutes: Int? }

        nonisolated struct JingleRotate: Codable, Sendable {
            /// Who rotates jingles: `mixer` (Liquidsoap) or `controller`.
            var owner: String?
            var ratio: Int?
            var mixerRatioMatches: Bool?
            var tracksSinceJingle: Int?
        }

        /// Only the small fields; prompts and responses aren't decoded.
        nonisolated struct Call: Codable, Sendable, Hashable {
            var kind: String?
            var ok: Bool?
            var ms: Double?
            var model: String?
            var t: Timestamp?
        }
    }

    nonisolated struct TTS: Codable, Sendable {
        var effectivePersona: PersonaRef?
        var spoken: Spoken?
        var fallback: Fallback?
        var jingle: Jingle?
        var recentCalls: [Call]?

        nonisolated struct Spoken: Codable, Sendable {
            var requested: String?
            var engine: String?
            var voice: String?
            var provider: String?
            /// The live voice is coming from a fallback engine.
            var fellBack: Bool?
            var warning: String?
        }

        nonisolated struct Fallback: Codable, Sendable {
            /// When false there's no last resort if the primary engine fails.
            var enabled: Bool?
            var engine: String?
            var usable: Bool?
        }

        nonisolated struct Jingle: Codable, Sendable { var engine: String? }

        nonisolated struct Call: Codable, Sendable, Hashable {
            var kind: String?
            var requested: String?
            var engine: String?
            var persona: String?
            var chars: Int?
            var fellBack: Bool?
            var ok: Bool?
            var ms: Double?
            var t: Timestamp?
        }
    }

    nonisolated struct Library: Codable, Sendable {
        var total: Int?
        var mirrorTotal: Int?
        var distinctArtists: Int?
        var withEmbedding: Int?
        var withAudioEmbedding: Int?
        var updatedAt: Timestamp?
    }

    nonisolated struct Subsonic: Codable, Sendable {
        var endpoints: [Endpoint]?
        var coverage: Coverage?

        nonisolated struct Endpoint: Codable, Sendable, Hashable {
            var endpoint: String?
            var calls: Int?
            var errors: Int?
            var avgMs: Double?
        }

        nonisolated struct Coverage: Codable, Sendable {
            var distinctSongs: Int?
            var totalSongResults: Int?
            var libraryTotal: Int?
        }
    }

    nonisolated struct Context: Codable, Sendable {
        var weather: StationContext.Weather?
        var clock: StationContext.Clock?
        var dominantMood: String?
        var festival: JSONValue?
        var date: DateInfo?

        nonisolated struct DateInfo: Codable, Sendable {
            var dayLabel: String?
            var season: String?
        }
    }

    nonisolated struct Session: Codable, Sendable {
        var id: String?
        var kind: String?
        var startedAt: Timestamp?
        var show: Named?
        var persona: Named?
        var programme: Programme?
        var handoffAired: Bool?
        var hostRevision: Int?

        nonisolated struct Named: Codable, Sendable { var id: String?; var name: String? }
        nonisolated struct Programme: Codable, Sendable { var status: String? }
    }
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

// MARK: - GET /system

/// Running containers only (via the read-only docker proxy), with no state or
/// uptime: a stopped container simply isn't listed.
nonisolated struct SystemResponse: Codable, Sendable {
    var t: Timestamp?
    var host: Host?
    var containers: [Container]?
    var dockerAvailable: Bool?

    nonisolated struct Host: Codable, Sendable {
        var cpus: Int?
        var loadavg: [Double]?
        var memTotal: Double?
        var memUsed: Double?
        /// Seconds.
        var uptime: Double?
    }

    nonisolated struct Container: Codable, Sendable, Hashable {
        var name: String?
        var service: String?
        var cpuPct: Double?
        var memUsed: Double?
        var memLimit: Double?
        var memPct: Double?
    }
}

// MARK: - Doctor

/// `GET /doctor/summary` (safe to poll).
nonisolated struct DoctorSummary: Codable, Sendable {
    var t: Timestamp?
    var counts: DoctorCounts?
    /// e.g. `healthy`.
    var overall: String?
}

nonisolated struct DoctorCounts: Codable, Sendable, Equatable {
    var ok: Int?
    var warn: Int?
    var fail: Int?
    var skip: Int?
}

/// `GET /doctor/last` (read-only).
nonisolated struct DoctorLast: Codable, Sendable {
    var report: DoctorReport?
}

nonisolated struct DoctorReport: Codable, Sendable {
    var t: Timestamp?
    var sections: [DoctorSection]?
    var counts: DoctorCounts?
}

nonisolated struct DoctorSection: Codable, Sendable, Hashable {
    var name: String?
    var findings: [Finding]?

    nonisolated struct Finding: Codable, Sendable, Hashable {
        var label: String?
        /// `ok | warn | fail | skip`
        var status: String?
        var detail: String?
    }
}

/// `GET /doctor/navidrome`: cached ~20 s, safe to poll.
nonisolated struct NavidromePing: Codable, Sendable {
    var ok: Bool?
    var reason: String?
}

// MARK: - Action responses

/// `POST /auto-pick` and `POST /dj/auto-link`.
nonisolated struct ToggleResponse: Codable, Sendable {
    var autoPick: Bool?
    var autoLink: Bool?
}

nonisolated struct OKResponse: Codable, Sendable {
    var ok: Bool?
}
