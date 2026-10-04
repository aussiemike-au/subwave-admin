import Foundation

// Producer routes. See docs/API_MAP.md §2.

/// A library row from `/dj/search`, `/dj/recent` or `/playlists/:id`.
///
/// `POST /dj/queue-track` pushes the whole body into the queue, so the row is
/// kept as received (`raw`) and sent back unchanged, apart from mapping
/// playlist rows' `durationSec` to `duration`.
nonisolated struct LibraryTrack: Codable, Sendable, Hashable, Identifiable {
    var raw: [String: JSONValue]

    var id: String { raw["id"]?.stringValue ?? "" }
    var title: String? { raw["title"]?.stringValue }
    var artist: String? { raw["artist"]?.stringValue }
    var album: String? { raw["album"]?.stringValue }
    var year: Int? { raw["year"]?.numberValue.map { Int($0) } }
    var genre: String? { raw["genre"]?.stringValue }
    var energy: String? { raw["energy"]?.stringValue }
    var bpm: Double? { raw["bpm"]?.numberValue }
    /// Search and recent rows use `duration`; playlist rows use `durationSec`.
    var duration: Double? { raw["duration"]?.numberValue ?? raw["durationSec"]?.numberValue }

    /// Set when the never-play blocklist would refuse it (queue-track returns 409).
    var isBlocked: Bool {
        switch raw["blockedBy"] {
        case nil, .null?: false
        default: true
        }
    }

    init(raw: [String: JSONValue]) { self.raw = raw }

    init(from decoder: Decoder) throws {
        raw = try decoder.singleValueContainer().decode([String: JSONValue].self)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(raw)
    }

    /// The `queue-track` body.
    var queueBody: [String: JSONValue] {
        var body = raw
        if body["duration"] == nil, let sec = body["durationSec"] { body["duration"] = sec }
        return body
    }

    /// A minimal row to put a removed queue item back. The server fills the
    /// rest from its library by id.
    init?(restoring item: QueueItem) {
        guard let id = item.subsonicID, let title = item.title else { return nil }
        var raw: [String: JSONValue] = ["id": .string(id), "title": .string(title)]
        if let artist = item.artist { raw["artist"] = .string(artist) }
        if let album = item.album { raw["album"] = .string(album) }
        self.raw = raw
    }
}

nonisolated struct LibraryResults: Codable, Sendable {
    var results: [LibraryTrack]?
    var hasMore: Bool?
}

nonisolated struct PlaylistResponse: Codable, Sendable {
    var entries: [LibraryTrack]?
}

nonisolated struct PlaylistsResponse: Codable, Sendable {
    var results: [PlaylistSummary]?
}

nonisolated struct PlaylistSummary: Codable, Sendable, Hashable, Identifiable {
    var id: String?
    var name: String?
    var songCount: Int?
}

/// `GET /similar-tracks`. Always 200; check `reason`.
nonisolated struct SimilarTracksResponse: Codable, Sendable {
    var results: [LibraryTrack]?
    /// `ok | no-audio-index | seed-not-found | seed-not-analysed | no-neighbours`
    var reason: String?
    var message: String?
}

nonisolated struct SkipResponse: Codable, Sendable, Equatable {
    var ok: Bool?
    var pending: Bool?
    var committed: Bool?

    /// The DJ's pick wasn't ready, so the auto playlist may fill the slot.
    var autoPlaylistMayFill: Bool { pending == true && committed != true }
}

nonisolated struct QueueTrackResponse: Codable, Sendable {
    var ok: Bool?
    var queuePosition: Int?
}

nonisolated struct OverrideResponse: Codable, Sendable {
    var override: ScheduleOverride?
}

/// Error bodies: `{error, reason}` (409 on queue removal) or `{error, fieldErrors}` (400).
nonisolated struct ErrorBody: Codable, Sendable {
    var error: String?
    var reason: String?
}
