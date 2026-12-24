import Foundation
import Observation
import SwiftUI

/// Jingle pads for the Producer tab: the same three as the Home Assistant
/// "Air now" buttons. Each airs as a sound effect over the music
/// (`POST /sfx/<name>/play`, `air` scope). Timed cues are held by the app and
/// fired at the moment, so they only run while the Producer tab is open; a cue
/// that comes due more than 20 s late is dropped rather than aired late.
@Observable
final class JingleCueModel {
    struct Pad: Identifiable, Hashable {
        /// The station's sound-effect name.
        let id: String
        let title: String
        let systemImage: String
    }

    /// The station's own uploaded sound effects (its jingles and drops), or the
    /// SUB/WAVE built-ins when it has none. From `GET /sfx`.
    private(set) var pads: [Pad] = []
    private(set) var padsLoaded = false
    @ObservationIgnored private var padsLoadedAt: Date?

    static func pads(from effects: [SoundEffect]) -> [Pad] {
        let own = effects.filter { $0.builtin != true }
        return (own.isEmpty ? effects : own)
            .sorted { $0.name < $1.name }
            .map { Pad(id: $0.name, title: title(for: $0.name), systemImage: icon(for: $0.name)) }
    }

    /// "dj-equinox-drop" → "DJ Equinox Drop".
    static func title(for name: String) -> String {
        name.split(whereSeparator: { $0 == "-" || $0 == "_" }).map { word in
            let w = String(word)
            return ["dj", "id", "fm", "am", "uk", "usa"].contains(w.lowercased()) ? w.uppercased() : w.prefix(1).uppercased() + w.dropFirst()
        }.joined(separator: " ")
    }

    static func icon(for name: String) -> String {
        let n = name.lowercased()
        if n.contains("drop") || n.contains("dj") { return "music.mic" }
        if n.contains("sting") || n.contains("ident") || n.contains("radio") { return "dot.radiowaves.left.and.right" }
        if n.contains("live") || n.contains("city") || n.contains("melbourne") { return "building.2" }
        if n.contains("scratch") || n.contains("vinyl") { return "opticaldisc" }
        if n.contains("horn") { return "megaphone" }
        if n.contains("applause") { return "hands.clap" }
        if n.contains("whoosh") { return "wind" }
        return "waveform"
    }

    /// Pull-to-refresh.
    func reloadPads() async {
        padsLoadedAt = nil
        await loadPadsIfStale()
    }

    private func loadPadsIfStale() async {
        if let at = padsLoadedAt, Date.now.timeIntervalSince(at) < 300 { return }
        guard let effects = try? await client.soundEffects() else { return }
        pads = Self.pads(from: effects)
        padsLoaded = true
        padsLoadedAt = .now
    }

    enum Timing: Hashable {
        case now
        case after(seconds: Int)
        /// In the last 30 s of the track on air.
        case trackEnd
        /// 10 s into the next track.
        case nextTrack

        var label: String {
            switch self {
            case .now: "Now"
            case .after(let s): s < 60 ? "In \(s) seconds" : "In \(s / 60) minute\(s == 60 ? "" : "s")"
            case .trackEnd: "End of this track"
            case .nextTrack: "Start of next track"
            }
        }
    }

    struct Cue: Identifiable {
        let id = UUID()
        let pad: Pad
        let timing: Timing
        let created = Date.now
        /// The track on air when it was cued (for end/next-track timing).
        var anchorTrackID: String?
        /// When it will fire, once known.
        var fireAt: Date?
        var waitingForDJ = false
    }

    private(set) var cues: [Cue] = []
    private(set) var result: (ok: Bool, text: String)?

    @ObservationIgnored private let client: SubWaveClient
    @ObservationIgnored private var lastSeam: SeamRead?

    init(client: SubWaveClient) {
        self.client = client
    }

    static let lateLimit: TimeInterval = 20
    static let djWaitLimit: TimeInterval = 30

    func cue(_ pad: Pad, _ timing: Timing) {
        var c = Cue(pad: pad, timing: timing)
        c.anchorTrackID = lastSeam?.current?.id
        if case .after(let s) = timing { c.fireAt = .now.addingTimeInterval(TimeInterval(s)) }
        if timing == .now { c.fireAt = .now }
        cues.append(c)
        result = nil
        // Don't wait for the next poll.
        Task { await tick() }
    }

    func cancel(_ id: UUID) {
        cues.removeAll { $0.id == id }
    }

    /// Runs while the Producer tab is on screen. Reads the seam (1 s while a
    /// cue is pending, 10 s otherwise) for track timing and the DJ's mic.
    func run() async {
        var idle = 0
        while !Task.isCancelled {
            await loadPadsIfStale()
            // 1 s steps, so a cue added mid-sleep is picked up within a second.
            if !cues.isEmpty || idle >= 10 {
                await tick()
                idle = 0
            } else {
                idle += 1
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    @ObservationIgnored private var ticking = false

    private func tick() async {
        guard !ticking else { return }
        ticking = true
        defer { ticking = false }
        guard let seam = try? await client.seam() else {
            // No seam read (older station or no read scope): untimed cues can still go.
            for cue in cues where (cue.fireAt ?? .distantFuture) <= .now {
                cues.removeAll { $0.id == cue.id }
                await fire(cue)
            }
            return
        }
        lastSeam = seam
        let asOf = seam.asOf.map { $0 / 1000 } ?? Date.now.timeIntervalSince1970
        // Station-clock instant → local Date, robust to clock skew between phone and server.
        func local(_ stationSeconds: Double) -> Date { .now.addingTimeInterval(stationSeconds - asOf) }

        for i in cues.indices {
            if cues[i].anchorTrackID == nil { cues[i].anchorTrackID = seam.current?.id }
            switch cues[i].timing {
            case .trackEnd:
                if seam.current?.id != cues[i].anchorTrackID {
                    // The track ended before we got there: air now rather than miss it.
                    cues[i].fireAt = cues[i].fireAt ?? .now
                } else if let start = seam.current?.startedAt, let dur = seam.current?.durationSec {
                    cues[i].fireAt = local(start / 1000 + dur - 30)
                }
            case .nextTrack:
                if let id = seam.current?.id, id != cues[i].anchorTrackID {
                    let start = seam.current?.startedAt.map { local($0 / 1000) } ?? .now
                    cues[i].fireAt = cues[i].fireAt ?? start.addingTimeInterval(10)
                }
            case .now, .after:
                break
            }
        }

        let voiceLeft = seam.voiceSecondsLeft
        for cue in cues {
            guard cues.contains(where: { $0.id == cue.id }), let fireAt = cue.fireAt, fireAt <= .now else { continue }
            // Cued inside the window already (e.g. "end of track" with 10 s left): due now, not late.
            let at = max(fireAt, cue.created)
            if Date.now.timeIntervalSince(at) > Self.lateLimit + (cue.waitingForDJ ? Self.djWaitLimit : 0) {
                cues.removeAll { $0.id == cue.id }
                result = (false, "“\(cue.pad.title)” wasn't aired: the app wasn't open when it was due.")
                continue
            }
            // Wait for Tom or Emma to finish, as the Home Assistant buttons do (up to 30 s).
            if voiceLeft > 0, Date.now.timeIntervalSince(at) < Self.djWaitLimit {
                if let i = cues.firstIndex(where: { $0.id == cue.id }) { cues[i].waitingForDJ = true }
                continue
            }
            cues.removeAll { $0.id == cue.id }
            await fire(cue)
        }
    }

    private func fire(_ cue: Cue) async {
        do {
            try await client.playSfx(cue.pad.id)
            result = (true, "“\(cue.pad.title)” is on air.")
        } catch let error as SubWaveError {
            result = (false, "“\(cue.pad.title)”: \(error.message)")
        } catch {
            result = (false, "“\(cue.pad.title)”: \(error.localizedDescription)")
        }
    }
}

/// Tap: air now. Long press: choose when.
struct JingleCard: View {
    @Environment(AdminAccess.self) private var access
    let model: JingleCueModel

    private let later: [JingleCueModel.Timing] = [
        .after(seconds: 30), .after(seconds: 60), .after(seconds: 120), .trackEnd, .nextTrack,
    ]

    var body: some View {
        Card(title: "Jingles", systemImage: "megaphone.fill") {
            if model.padsLoaded && model.pads.isEmpty {
                QuietText("This station has no sound effects yet. Upload jingles in the web admin under Imaging, then pull to refresh.")
            } else if !model.padsLoaded {
                ProgressView().tint(Brand.inkSoft)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(model.pads) { pad in
                    Button {
                        model.cue(pad, .now)
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: pad.systemImage).font(.system(size: 26, weight: .bold))
                            Text(pad.title)
                                .font(.footnote.weight(.semibold))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(Brand.ink)
                        .frame(maxWidth: .infinity, minHeight: 92)
                        .background(Brand.indigo, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Brand.pink.opacity(0.7), lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        ForEach(later, id: \.self) { timing in
                            Button(timing.label, systemImage: icon(timing)) { model.cue(pad, timing) }
                        }
                    }
                    .accessibilityHint("Plays now. Touch and hold to choose when.")
                }
            }
            .disabled(!access.canPoll(needing: .air))

            if !access.allows(.air) {
                QuietText("Jingles need the air scope. Pair again with air ticked.")
            }

            ForEach(model.cues) { cue in pending(cue) }

            if let result = model.result {
                Label(result.text, systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(result.ok ? Brand.good : Brand.amber)
            }
            Text("Tap to play now over the music; touch and hold for later. Timed cues need this screen open.")
                .font(.caption)
                .foregroundStyle(Brand.muted)
        }
    }

    private func pending(_ cue: JingleCueModel.Cue) -> some View {
        HStack {
            Image(systemName: "timer").foregroundStyle(Brand.amber)
            VStack(alignment: .leading, spacing: 2) {
                Text(cue.pad.title).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
                Group {
                    if cue.waitingForDJ {
                        Text("Waiting for the DJ to finish")
                    } else if let at = cue.fireAt, at > .now {
                        Text("\(cue.timing.label) · \(Text(timerInterval: Date.now...at, countsDown: true))")
                    } else if cue.timing == .nextTrack {
                        Text("Waiting for the next track")
                    } else {
                        Text(cue.timing.label)
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Brand.inkSoft)
            }
            Spacer()
            Button("Cancel", role: .destructive) { model.cancel(cue.id) }
                .font(.subheadline)
        }
    }

    private func icon(_ timing: JingleCueModel.Timing) -> String {
        switch timing {
        case .now: "play.fill"
        case .after: "timer"
        case .trackEnd: "forward.end"
        case .nextTrack: "backward.end.alt"
        }
    }
}
