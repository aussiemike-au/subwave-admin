import Foundation

/// How the current track's length interacts with a takeover's window.
///
/// A takeover's clock starts when it's requested (`startedAt = now`), but the
/// show only goes on air at the next track boundary, and it only gives way at a
/// boundary too. Sub Wave can fade a long track at a show change
/// (`fadeAtShowEnd`, #1574), but that's off at Equinox, it's stamped when a
/// track is handed to the mixer (so never on the track already playing), and
/// it skips requests and studio tracks. So a long track delays the start and
/// overruns the end.
nonisolated enum TakeoverTiming {
    /// The server's own tolerance before it treats a track as running into the
    /// next show (`BOUNDARY_TOLERANCE_SEC` in broadcast/show-boundary.ts).
    static let tolerance: TimeInterval = 60

    /// For a live takeover: how long the show will run past its end, if more than the tolerance.
    static func overrun(trackEndsAt: Date, takeoverEndsAt: Date) -> TimeInterval? {
        let over = trackEndsAt.timeIntervalSince(takeoverEndsAt)
        return over > tolerance ? over : nil
    }

    enum Start: Equatable {
        /// Lands within the tolerance; nothing worth saying.
        case onTime
        /// Waits for the current track, so it gets `airtime` instead of the full window.
        case delayed(startsAt: Date, airtime: TimeInterval)
        /// The current track outlasts the whole window, so the show never airs.
        case neverAirs(trackEndsAt: Date)
    }

    /// For a takeover about to be requested now and run until `expiresAt`.
    static func start(now: Date = .now, trackEndsAt: Date, expiresAt: Date) -> Start {
        let wait = trackEndsAt.timeIntervalSince(now)
        guard wait > tolerance else { return .onTime }
        let airtime = expiresAt.timeIntervalSince(trackEndsAt)
        return airtime > tolerance ? .delayed(startsAt: trackEndsAt, airtime: airtime) : .neverAirs(trackEndsAt: trackEndsAt)
    }
}
