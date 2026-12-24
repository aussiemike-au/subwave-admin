import Foundation

// MARK: - Device pairing (SUB/WAVE 1.38)

/// `POST /pair` 200: the token is shown once, then only its hash is kept server-side.
nonisolated struct PairResponse: Decodable, Sendable {
    var token: String
    var id: String?
    var name: String?
    var scopes: [String]?
}

/// Error bodies from `/pair` (`code`, `triesLeft`) and scope refusals (`code: "scope"`, `needs`).
nonisolated struct PairRefusal: Decodable, Sendable {
    var error: String?
    var code: String?
    var triesLeft: Int?
    var needs: String?
}

/// `GET /tokens/me`: `kind` is "token" for a paired device, "admin" for the password.
nonisolated struct TokenMe: Decodable, Sendable {
    var kind: String?
    var id: String?
    var name: String?
    var scopes: [String]?
}

// MARK: - Setup and sound effects

/// What the setup wizard learned about a station.
nonisolated struct StationProbe: Sendable {
    var status: String?
    /// The station's name, as the DJ says it.
    var name: String?
    /// nil: couldn't tell.
    var pairing: Bool?
}

nonisolated struct SoundEffectsResponse: Decodable, Sendable {
    var sfx: [SoundEffect]?
}

nonisolated struct SoundEffect: Decodable, Sendable, Hashable {
    var name: String
    var description: String?
    var durationSec: Double?
    /// Shipped with SUB/WAVE (record scratch, airhorn…) rather than uploaded by the station.
    var builtin: Bool?
    var source: String?
}

// MARK: - GET /dj/seam

nonisolated enum SeamSide: String, Codable, Sendable {
    /// The seam into a track: sweep, blend, dissolve, chop.
    case entry
    /// The seam out of a track: washout, loop.
    case exit

    var effects: [String] {
        switch self {
        case .entry: ["sweep", "blend", "dissolve", "chop"]
        case .exit: ["washout", "loop"]
        }
    }
}

/// The seam read (schemas/transitions.ts `seamReadSchema`). Times are epoch ms.
/// Every field is optional so an older or newer station still decodes.
nonisolated struct SeamRead: Decodable, Sendable {
    var asOf: Double?
    /// Asks can land on any upcoming track marked `takesAsk`, not only the next.
    var asksAhead: Bool?
    var crossfadeSec: Double?
    /// Gestures switched off in the station's transition settings.
    var switchedOff: [String]?
    var current: SeamItem?
    var upcoming: [SeamItem]?
    var fadeOut: FadeOut?
    var markers: Markers?

    nonisolated struct FadeOut: Decodable, Sendable {
        var durationSec: Double?
    }

    /// Marker stamps are epoch ms on the station's clock: compare with `asOf`.
    nonisolated struct Markers: Decodable, Sendable {
        var voice: Clip?
        /// DJ speech from the last two minutes, oldest first.
        var voices: [Clip]?
    }

    nonisolated struct Clip: Decodable, Sendable {
        var startedAt: Double?
        var durationSec: Double?
    }

    /// Seconds of DJ speech still to air, measured on the station's clock (0 when the mic is clear).
    var voiceSecondsLeft: Double {
        guard let asOf else { return 0 }
        let clips = (markers?.voices ?? []) + [markers?.voice].compactMap { $0 }
        let ends = clips.compactMap { c -> Double? in
            guard let s = c.startedAt else { return nil }
            // Unmeasured clip length: assume a typical link.
            return s + (c.durationSec ?? 20) * 1000
        }
        return max(0, ((ends.max() ?? 0) - asOf) / 1000)
    }
}

nonisolated struct SeamItem: Decodable, Sendable {
    var id: String?
    var title: String?
    var artist: String?
    var bpm: Double?
    var musicalKey: String?
    var durationSec: Double?
    /// Handed to the mixer: its seam is locked in.
    var sent: Bool?
    /// The six gestures as armed, once sent.
    var armed: [String: Bool]?
    var crossSec: Double?
    var showFade: Bool?
    var stemSeam: Bool?
    var stemBlend: Bool?
    var stemBeats: Bool?
    /// The DJ's own ask on this pick.
    var transitionAsk: String?
    var askedBy: Sides?
    var operatorAsk: Sides?
    var operatorAskLapsed: Lapse?
    var takesAsk: Bool?
    /// "entry": only an entry ask can land on this row.
    var takesAskSide: String?
    var mixDrops: [Drop]?
    var seamIn: SeamIn?
    /// On `current`.
    var startedAt: Double?
    /// On `upcoming`: forecast fade start.
    var airsAt: Double?

    nonisolated struct Sides: Decodable, Sendable {
        var entry: String?
        var exit: String?

        func value(_ side: SeamSide) -> String? { side == .entry ? entry : exit }
    }

    nonisolated struct Lapse: Decodable, Sendable {
        var effect: String?
        var reason: String?
    }

    nonisolated struct Drop: Decodable, Sendable {
        var effect: String?
        var reason: String?
        var label: String?
    }

    nonisolated struct SeamIn: Decodable, Sendable {
        var label: String?
        var source: String?
    }

    var displayTitle: String {
        [title, artist].compactMap { $0 }.joined(separator: " — ").nilIfEmpty ?? "Unknown track"
    }

    var bpmText: String? { bpm.map { "\(Int($0.rounded())) BPM" } }

    /// The gestures armed on one side, once sent.
    func armedEffects(_ side: SeamSide) -> [String] {
        side.effects.filter { armed?[$0] == true }
    }

    var airsAtDate: Date? { airsAt.map { Date(timeIntervalSince1970: $0 / 1000) } }
}

/// `POST /dj/seam/ask` 200.
nonisolated struct SeamAskResponse: Decodable, Sendable {
    var ok: Bool?
    var trackId: String?
    var side: String?
    var effect: String?
}

private extension String {
    nonisolated var nilIfEmpty: String? { isEmpty ? nil : self }
}
