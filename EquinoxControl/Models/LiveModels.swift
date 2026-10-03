import Foundation

// Public live-state routes. Shapes verified against SUB/WAVE v1.16.0 and the
// fixtures in Fixtures/. See docs/API_MAP.md §1.

// MARK: - GET /now-playing

nonisolated struct NowPlayingResponse: Codable, Sendable {
    var nowPlaying: NowPlayingTrack?
    var context: StationContext?
    var dj: DJInfo?
    /// Use these avatars, not `context.activeShow.persona.avatar` (a raw filename).
    var activeShow: ActiveShowSummary?
    var session: SessionInfo?
    var listeners: ListenerCount?
    var streamOnline: Bool?
    var streamBitrate: Int?
    var stream: StreamInfo?
    var llmTokens: Int?
    var timezone: String?
    var locale: String?
}

nonisolated struct NowPlayingTrack: Codable, Sendable, Hashable {
    var subsonicID: String?
    var title: String?
    var artist: String?
    var album: String?
    var year: Int?
    var genre: String?
    var genres: [String]?
    var bpm: Double?
    var musicalKey: String?
    var energy: String?
    var moods: [String]?
    /// Playable span in seconds. There's no start time here: use `/state.current.startedAt`.
    var duration: Double?

    enum CodingKeys: String, CodingKey {
        case subsonicID = "subsonic_id"
        case title, artist, album, year, genre, genres, bpm, musicalKey, energy, moods, duration
    }
}

nonisolated struct StationContext: Codable, Sendable {
    var at: Timestamp?
    var weather: Weather?
    var clock: Clock?
    var dominantMood: String?
    /// The full show definition, including `playlistIds`.
    var activeShow: ShowDefinition?

    nonisolated struct Weather: Codable, Sendable {
        var condition: String?
        var temp: Double?
        var tempUnit: String?
        var location: String?
    }

    nonisolated struct Clock: Codable, Sendable {
        var hhmm: String?
        var display: String?
    }
}

nonisolated struct ShowDefinition: Codable, Sendable {
    var id: String?
    var name: String?
    var topic: String?
    var playlistIds: [String]?
    var pauseTalk: Bool?
}

nonisolated struct ActiveShowSummary: Codable, Sendable {
    var name: String?
    var persona: PersonaRef?
    var guests: [PersonaRef]?
}

nonisolated struct PersonaRef: Codable, Sendable, Hashable, Identifiable {
    var id: String?
    var name: String?
    /// `/persona-avatar/<id>`, without the `/api` prefix.
    var avatar: String?
}

nonisolated struct DJInfo: Codable, Sendable {
    var name: String?
    var tagline: String?
    var avatar: String?
    var station: String?
}

/// An object, not a number. See API_MAP Discrepancies, item 5.
nonisolated struct ListenerCount: Codable, Sendable {
    var current: Int?
    var peak: Int?
}

nonisolated struct StreamInfo: Codable, Sendable {
    var mount: String?
    var format: String?
    var bitrate: Int?
    var bufferSeconds: Double?
}

// MARK: - GET /state

nonisolated struct StateResponse: Codable, Sendable {
    var current: QueueItem?
    var upcoming: [QueueItem]?
    var history: [QueueItem]?
    var nextTransition: String?
    var djLog: [DJLogEntry]?
    var autoPick: Bool?
    var autoLink: Bool?
    var pickerBusy: Bool?
    /// Paused because nobody is listening.
    var streamIdle: Bool?
    /// The emergency loop is on air.
    var musicStarved: Bool?
    var musicStarvedSince: Timestamp?
    var privacy: Privacy?
    var timezone: String?

    nonisolated struct Privacy: Codable, Sendable {
        var privatePlayer: Bool?
        var listenerAuth: Bool?
    }
}

nonisolated struct QueueItem: Codable, Sendable, Hashable {
    var subsonicID: String?
    var title: String?
    var artist: String?
    var album: String?
    var requestedBy: String?
    var source: TrackSource?
    var startedAt: Timestamp?
    var endedAt: Timestamp?
    var queuedAt: Timestamp?
    /// Already handed to Liquidsoap. Shown with a lock.
    var sent: Bool?
    var block: Block?
    var stemSeam: Bool?

    nonisolated struct Block: Codable, Sendable, Hashable {
        var id: String?
        var label: String?
        var index: Int?
        var size: Int?
    }

    enum CodingKeys: String, CodingKey {
        case subsonicID = "subsonic_id"
        case title, artist, album, requestedBy, source, startedAt, endedAt, queuedAt, sent, block, stemSeam
    }
}

nonisolated enum TrackSource: LenientEnum {
    case ai, auto, request, studio, block
    case other(String)

    init(lenient raw: String) {
        switch raw {
        case "ai": self = .ai
        case "auto": self = .auto
        case "request": self = .request
        case "studio": self = .studio
        case "block": self = .block
        default: self = .other(raw)
        }
    }

    init?(rawValue: String) { self.init(lenient: rawValue) }

    var rawValue: String {
        switch self {
        case .ai: "ai"
        case .auto: "auto"
        case .request: "request"
        case .studio: "studio"
        case .block: "block"
        case .other(let s): s
        }
    }
}

nonisolated struct DJLogEntry: Codable, Sendable, Hashable {
    /// `Date.now() + Math.random()` on the server, so a decimal number.
    var id: Double?
    var kind: String?
    var message: String?
    var meta: JSONValue?
    var t: Timestamp?

    /// Kinds that explain why a track is on air (spec §4.1).
    static let whyKinds: Set<String> = ["picker", "ai-pick", "intent"]
}

// MARK: - GET /session

nonisolated struct SessionResponse: Codable, Sendable {
    var session: SessionInfo?
    var messages: [SessionMessage]?
}

nonisolated struct SessionInfo: Codable, Sendable, Hashable {
    var id: String?
    var kind: String?
    var key: String?
    var startedAt: Timestamp?
    var show: String?
}

nonisolated struct SessionMessage: Codable, Sendable, Hashable {
    var t: Timestamp?
    /// `event | dj | track | segment`. Spoken links are `segment`; `dj` is the
    /// picker's reasoning (see API_MAP Discrepancies, item 16).
    var role: String?
    var kind: String?
    var text: String?
    var meta: JSONValue?

    /// Words that went out on air: a spoken segment, or a pick that carried a line to say.
    var isOnAir: Bool {
        switch role {
        case "segment": true
        case "dj": !(meta?["say"]?.stringValue ?? "").isEmpty
        default: false
        }
    }

    var speaker: String? { meta?["personaName"]?.stringValue }
}

// MARK: - GET /schedule

nonisolated struct ScheduleResponse: Codable, Sendable {
    var shows: [ShowSummary]?
    var personas: [Persona]?
    /// A live takeover, or nil. Expired overrides already come back as nil.
    var override: ScheduleOverride?
    var timezone: String?
}

nonisolated struct ShowSummary: Codable, Sendable, Hashable, Identifiable {
    var id: String?
    var name: String?
    var topic: String?
    var personaId: String?
    var guestPersonaIds: [String]?
}

nonisolated struct Persona: Codable, Sendable, Hashable, Identifiable {
    var id: String?
    var name: String?
    var tagline: String?
    var avatar: String?
}

nonisolated struct ScheduleOverride: Codable, Sendable, Hashable {
    /// nil means a Default programming takeover.
    var showId: String?
    var startedAt: Timestamp?
    var expiresAt: Timestamp?
}

// MARK: - GET /health

nonisolated struct HealthResponse: Codable, Sendable {
    /// `on-air`, or `starting` (with a 503) while the controller boots.
    var status: String?
}
