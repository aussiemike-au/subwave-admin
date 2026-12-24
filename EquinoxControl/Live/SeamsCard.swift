import SwiftUI

/// The long-press preview for a Shape button.
private struct ShapeInfo: View {
    let effect: String
    let side: SeamSide
    let switchedOff: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(SeamsCard.name(effect), systemImage: SeamsCard.icon(effect))
                .font(.title3.weight(.bold))
                .foregroundStyle(Brand.pink)
            Text(side == .entry ? "How the next track comes in" : "How this track goes out")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Brand.muted)
            Text(SeamsCard.about(effect))
                .font(.body)
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
            if switchedOff {
                Label("Switched off in the station's transition settings.", systemImage: "nosign")
                    .font(.footnote)
                    .foregroundStyle(Brand.amber)
            }
        }
        .padding(20)
        .frame(width: 320, alignment: .leading)
        .background(Brand.indigo)
    }
}

/// The next open seam (`GET /dj/seam`) with Shape buttons (`POST /dj/seam/ask`).
/// Reading needs the `read` scope; pressing a Shape needs `air`.
struct SeamsCard: View {
    @Environment(AdminAccess.self) private var access
    var model: LiveModel

    var body: some View {
        if access.canPoll(needing: .read) {
            Card(title: "Seams", systemImage: "arrow.triangle.merge") {
                content
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let error = model.seamError {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(Brand.amber)
        }
        if let target = model.seamTarget {
            // Read-only: what's coming up.
            pair(from: model.seamFrom, into: target)
            planned(target)
            if access.allows(.air) {
                controls(target)
            } else {
                QuietText("Shaping seams needs the air scope. Pair again with air ticked.")
            }
        } else if model.seam != nil {
            QuietText("The next seam is already with the mixer. Shapes open up once the next track is picked.")
        } else if model.seamError == nil {
            ProgressView().tint(Brand.inkSoft)
        }
    }

    // MARK: Pieces

    private func pair(from: SeamItem?, into target: SeamItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("NEXT MIX").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Brand.muted)
            if let from { trackLine(from, icon: "play.circle") }
            HStack(spacing: 6) {
                Image(systemName: "arrow.down").foregroundStyle(Brand.muted)
                if let airs = target.airsAtDate, airs > .now {
                    Text("in \(Text(timerInterval: Date.now...airs, countsDown: true))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Brand.muted)
                }
                if let gap = bpmGap(from, target) {
                    Badge(text: gap.text, systemImage: "metronome", tint: gap.big ? Brand.amber : Brand.good)
                }
            }
            trackLine(target, icon: "forward.circle")
        }
    }

    private func trackLine(_ item: SeamItem, icon: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(Brand.violet)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.ink)
                    .lineLimit(1)
                Text([item.bpmText, item.musicalKey].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(Brand.inkSoft)
            }
        }
    }

    /// What the seam will do now: the operator's ask, else the DJ's, else a crossfade.
    @ViewBuilder private func planned(_ target: SeamItem) -> some View {
        let entry = target.operatorAsk?.entry ?? target.transitionAsk.flatMap { SeamSide.entry.effects.contains($0) || $0 == "normal" ? $0 : nil }
        let who = target.askedBy?.entry == "operator" ? "you" : (target.askedBy?.entry == "dj" ? "the DJ" : nil)
        VStack(alignment: .leading, spacing: 4) {
            Text("Planned: \(entry.map(Self.name) ?? "Crossfade")\(who.map { " (asked by \($0))" } ?? "")")
                .font(.footnote)
                .foregroundStyle(Brand.inkSoft)
            if target.stemSeam == true || target.stemBlend == true || target.stemBeats == true {
                Text("Stem transition prepared").font(.caption).foregroundStyle(Brand.good)
            }
            if let lapse = target.operatorAskLapsed, let effect = lapse.effect {
                Text("Your \(Self.name(effect)) ask lapsed: the track now follows a different one.")
                    .font(.caption)
                    .foregroundStyle(Brand.amber)
            }
        }
    }

    /// The interactive part, set apart from the read-only info above it.
    private func controls(_ target: SeamItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "hand.tap.fill").foregroundStyle(Brand.pink)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Shape the next mix")
                        .font(.headline)
                        .foregroundStyle(Brand.ink)
                    Text("Tap a style to tell the mixer how to blend these two tracks. Touch and hold one to see what it does.")
                        .font(.caption)
                        .foregroundStyle(Brand.inkSoft)
                }
            }
            shapeRow(.entry, target: target, title: "HOW IT COMES IN")
            if target.takesAskSide != "entry" {
                shapeRow(.exit, target: target, title: "HOW IT GOES OUT (at its end)")
            }
            if model.isAsking {
                ProgressView().tint(Brand.inkSoft)
            } else if let result = model.seamAskResult {
                Label(result.text, systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(result.ok ? Brand.good : Brand.amber)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.pink.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Brand.pink.opacity(0.55), lineWidth: 1.5))
        .padding(.top, 4)
    }

    private func shapeRow(_ side: SeamSide, target: SeamItem, title: String) -> some View {
        let current = target.operatorAsk?.value(side)
        let off = Set(model.seam?.switchedOff ?? [])
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Brand.muted)
            FlowLayout(spacing: 8) {
                ForEach(["normal"] + side.effects, id: \.self) { effect in
                    let selected = current == effect
                    Button {
                        Task { await model.askSeam(track: target, effect: effect, side: side) }
                    } label: {
                        Label(Self.name(effect), systemImage: selected ? "checkmark" : Self.icon(effect))
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .foregroundStyle(selected ? Color.white : Brand.ink)
                            .background(selected ? Brand.pink : Brand.indigo, in: Capsule())
                            .overlay(Capsule().strokeBorder(Brand.pink.opacity(selected ? 0 : 0.6), lineWidth: 1.5))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isAsking || off.contains(effect))
                    .opacity(off.contains(effect) ? 0.35 : 1)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityHint(off.contains(effect) ? "Switched off in the station's settings" : Self.about(effect))
                    // Long press: what it does, with a button to use it.
                    .contextMenu {
                        if !off.contains(effect) {
                            Button {
                                Task { await model.askSeam(track: target, effect: effect, side: side) }
                            } label: {
                                Label("Use \(Self.name(effect))", systemImage: Self.icon(effect))
                            }
                        }
                    } preview: {
                        ShapeInfo(effect: effect, side: side, switchedOff: off.contains(effect))
                    }
                }
                if current != nil {
                    Button {
                        Task { await model.askSeam(track: target, effect: nil, side: side) }
                    } label: {
                        Label("Clear", systemImage: "xmark")
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 40)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Brand.inkSoft)
                    .disabled(model.isAsking)
                }
            }
        }
    }

    nonisolated static func icon(_ effect: String) -> String {
        switch effect {
        case "normal": "arrow.left.and.right"
        case "sweep": "wind"
        case "blend": "square.stack.3d.down.forward"
        case "dissolve": "aqi.medium"
        case "chop": "scissors"
        case "washout": "water.waves"
        case "loop": "repeat"
        default: "sparkles"
        }
    }

    /// What each gesture sounds like, from the station's own descriptions.
    nonisolated static func about(_ effect: String) -> String {
        switch effect {
        case "normal":
            "A plain crossfade: the old track fades out as the new one fades in. Safe for any pair."
        case "sweep":
            "The old track sinks under a closing filter while the new one rises clean. A dramatic gear change, good when the two tracks clash."
        case "blend":
            "A smooth handover between two tempo- and key-matched tracks, so the pair sounds like one continuous piece. Uses stems when both tracks are prepared."
        case "dissolve":
            "The old track melts into a beatless reverb wash under the new one. The smooth way to hide a big jump in style or tempo."
        case "chop":
            "The old track is cut up on its own beat, its stabs thinning out as the new one rises through the gaps. The percussive way to lift the energy."
        case "washout":
            "As this track ends, it dissolves into an echo tail timed to its beat. Good for a dramatic ending."
        case "loop":
            "As this track ends, its last bar repeats on the beat while the next track comes in, like a DJ looping out."
        default:
            "A transition effect."
        }
    }

    // MARK: Helpers

    nonisolated static func name(_ effect: String) -> String {
        effect == "normal" ? "Crossfade" : effect.capitalized
    }

    private func bpmGap(_ from: SeamItem?, _ to: SeamItem) -> (text: String, big: Bool)? {
        guard let a = from?.bpm, let b = to.bpm, a > 0 else { return nil }
        let diff = b - a
        let pct = abs(diff) / a * 100
        let sign = diff >= 0 ? "+" : "−"
        return ("\(sign)\(Int(abs(diff).rounded())) BPM", pct > 4)
    }
}
