import Foundation

/// The queue operations "Pick next from 5" needs. `SubWaveClient` conforms; tests use a fake.
nonisolated protocol QueueControl: Sendable {
    func removeFromQueue(subsonicID: String) async throws -> QueueRemoveOutcome
    func queueTrack(_ track: LibraryTrack) async throws -> QueueTrackResponse
    func skip() async throws -> SkipResponse
    func state() async throws -> StateResponse
}

extension SubWaveClient: QueueControl {}

/// What actually happened, for an honest report (spec §4.2 step 6).
struct PickNextResult {
    var pick: LibraryTrack
    var playNow: Bool
    /// nil when the pick was queued; otherwise why not.
    var failure: String?
    /// Couldn't be pulled back from Liquidsoap. They play before the pick.
    var lockedIn: [QueueItem] = []
    /// Removed to make room for the pick.
    var cleared: [QueueItem] = []
    /// Put back after a failure.
    var restored: [QueueItem] = []
    /// Removed, and couldn't be put back.
    var restoreFailed: [QueueItem] = []
    var skip: SkipResponse?
    var skipFailure: String?
    var finalState: StateResponse?

    var succeeded: Bool { failure == nil }

    /// The pick's place in the refreshed queue (0 = next), if it's there.
    var pickPosition: Int? {
        finalState?.upcoming?.firstIndex { $0.subsonicID == pick.id }
    }

    /// True when the pick is already on air after Play now.
    var pickIsPlaying: Bool { finalState?.current?.subsonicID == pick.id }
}

/// Spec §4.2 "Pick next from 5", steps 3–6. Clears the whole upcoming queue
/// (including `sent` items, which the server tries to recall), queues the pick,
/// and skips for Play now. If anything fails after removals start, the removed
/// items are queued again.
struct PickNextFlow {
    let queue: any QueueControl

    func run(pick: LibraryTrack, playNow: Bool, upcoming: [QueueItem]) async -> PickNextResult {
        var result = PickNextResult(pick: pick, playNow: playNow)

        for item in upcoming {
            guard let id = item.subsonicID else {
                result.lockedIn.append(item)
                continue
            }
            do {
                switch try await queue.removeFromQueue(subsonicID: id) {
                case .removed: result.cleared.append(item)
                case .alreadyPlaying: result.lockedIn.append(item)
                case .notQueued: break
                }
            } catch {
                await restore(&result)
                result.failure = "Couldn't clear the queue: \(Self.describe(error))"
                return result
            }
        }

        do {
            _ = try await queue.queueTrack(pick)
        } catch {
            await restore(&result)
            result.failure = "Couldn't queue \(pick.title ?? "the track"): \(Self.describe(error))"
            return result
        }

        if playNow {
            do {
                result.skip = try await queue.skip()
            } catch {
                result.skipFailure = Self.describe(error)
            }
        }

        result.finalState = try? await queue.state()
        return result
    }

    private func restore(_ result: inout PickNextResult) async {
        for item in result.cleared {
            if let row = LibraryTrack(restoring: item), (try? await queue.queueTrack(row)) != nil {
                result.restored.append(item)
            } else {
                result.restoreFailed.append(item)
            }
        }
        result.cleared = []
    }

    static func describe(_ error: Error) -> String {
        (error as? SubWaveError)?.message ?? (error as? BridgeError)?.message ?? error.localizedDescription
    }
}
