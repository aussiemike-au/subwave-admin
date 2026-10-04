import SwiftUI
import UIKit

// Read-only panels mirroring the web Debug page (spec §5.4).

/// Doctor summary, Navidrome reachability, and the Run Doctor button.
struct HealthCard: View {
    let model: DebugModel
    var runDoctor: () -> Void

    var body: some View {
        Card(title: "Health", systemImage: "stethoscope") {
            if let s = model.summary {
                HStack(alignment: .firstTextBaseline) {
                    Text((s.overall ?? "unknown").capitalized)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(overallTint(s))
                    Spacer()
                    Text("Doctor \(model.clock.dayAndTime(s.t?.date))").font(.caption).foregroundStyle(Brand.muted)
                }
                FlowLayout(spacing: 6) {
                    countBadge("ok", s.counts?.ok, Brand.good, "checkmark")
                    countBadge("warn", s.counts?.warn, Brand.warn, "exclamationmark.triangle")
                    countBadge("fail", s.counts?.fail, Brand.bad, "xmark.octagon")
                    countBadge("skipped", s.counts?.skip, Brand.muted, "minus.circle")
                }
            } else {
                QuietText("No Doctor summary yet.")
            }
            if let n = model.navidrome {
                Label(n.ok == true ? "Navidrome reachable" : "Navidrome unreachable\(n.reason.map { ": \($0)" } ?? "")",
                      systemImage: n.ok == true ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .font(.footnote)
                    .foregroundStyle(n.ok == true ? Brand.good : Brand.bad)
            }
            Button(action: runDoctor) {
                Label(model.doctorRunning ? "Running checks…" : "Run Doctor", systemImage: "stethoscope")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(Brand.pink)
            .disabled(model.doctorRunning)
            if let error = model.doctorError {
                Text(error).font(.footnote).foregroundStyle(Brand.bad)
            }
            if model.doctorRunning || !model.doctorSections.isEmpty {
                ForEach(model.doctorSections, id: \.self) { DoctorSectionView(section: $0) }
            }
        }
    }

    private func overallTint(_ s: DoctorSummary) -> Color {
        if (s.counts?.fail ?? 0) > 0 { return Brand.bad }
        if (s.counts?.warn ?? 0) > 0 { return Brand.warn }
        return Brand.good
    }

    private func countBadge(_ label: String, _ n: Int?, _ tint: Color, _ icon: String) -> some View {
        Badge(text: "\(n ?? 0) \(label)", systemImage: icon, tint: tint)
    }
}

struct DoctorSectionView: View {
    var section: DoctorSection

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(section.name ?? "Checks").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
            ForEach(section.findings ?? [], id: \.self) { f in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: icon(f.status)).foregroundStyle(tint(f.status)).font(.caption)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.label ?? "").font(.footnote.weight(.semibold)).foregroundStyle(Brand.inkSoft)
                        if let detail = f.detail { Text(detail).font(.caption).foregroundStyle(Brand.muted) }
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(f.status ?? "")
            }
        }
        .padding(.top, 4)
    }

    private func icon(_ status: String?) -> String {
        switch status {
        case "ok": "checkmark.circle.fill"
        case "warn": "exclamationmark.triangle.fill"
        case "fail": "xmark.octagon.fill"
        default: "minus.circle"
        }
    }

    private func tint(_ status: String?) -> Color {
        switch status {
        case "ok": Brand.good
        case "warn": Brand.warn
        case "fail": Brand.bad
        default: Brand.muted
        }
    }
}

struct DebugPanels: View {
    let model: DebugModel

    var body: some View {
        if let error = model.debugError {
            Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Brand.amber)
        }
        let d = model.debug

        Panel(title: "Stream and mounts", icon: "antenna.radiowaves.left.and.right", startOpen: true) {
            if let np = d?.nowPlaying {
                kv("Mixer playing", [np.title, np.artist].compactMap { $0 }.joined(separator: " · "))
            }
            if let ice = d?.icecast {
                kv("Icecast title", ice.title)
                kv("Listeners", "\(ice.listeners ?? 0) (peak \(ice.listenerPeak ?? 0))")
                kv("Bitrate", ice.bitrate.map { "\($0) kbps" })
            }
            ForEach(d?.mounts?.list ?? [], id: \.self) { m in
                HStack {
                    Text(m.path ?? "").font(.footnote.monospaced()).foregroundStyle(Brand.ink)
                    Spacer()
                    if m.configured == true {
                        Badge(text: m.live == true ? "Live" : "Down",
                              systemImage: m.live == true ? "dot.radiowaves.left.and.right" : "xmark.octagon",
                              tint: m.live == true ? Brand.good : Brand.bad)
                    } else {
                        Text("Off").font(.caption).foregroundStyle(Brand.muted)
                    }
                }
            }
        }

        Panel(title: "LLM", icon: "brain") {
            kv("Model", d?.llm?.activeModel)
            kv("Voice", onOff(d?.llm?.voice?.enabled))
            kv("Clock checks", onOff(d?.llm?.clock?.enabled))
            kv("Talk only between tracks", onOff(d?.llm?.talkAir?.onlyBetweenTracks))
            kv("Handover offset", d?.llm?.handover?.offsetMinutes.map { "\($0) min" })
            if let b = d?.llm?.budget {
                kv("Tokens today (UTC)", "\((b.usedToday ?? 0).formatted(.number.notation(.compactName)))\(b.enabled == true ? " of \((b.cap ?? 0).formatted(.number.notation(.compactName)))" : " · no cap")")
            }
            recentLLM(d?.llm?.recentCalls ?? [])
        }

        Panel(title: "Voice routing (TTS)", icon: "waveform", startOpen: true) {
            if let spoken = d?.tts?.spoken {
                if spoken.fellBack == true {
                    warning("Falling back: \(spoken.requested ?? "the requested engine") isn't answering, so \(spoken.engine ?? "a fallback") is speaking.\(spoken.warning.map { " \($0)" } ?? "")", Brand.bad)
                }
                kv("Persona", d?.tts?.effectivePersona?.name)
                kv("Requested", spoken.requested.map(engineName))
                kv("Speaking", spoken.engine.map(engineName))
                kv("Voice", spoken.voice)
            }
            if let fb = d?.tts?.fallback {
                if fb.enabled == false {
                    warning("Last-resort fallback is off: if RunPod and ElevenLabs both fail, the DJ goes silent.", Brand.warn)
                }
                kv("Fallback", fb.enabled == true ? "\(fb.engine.map(engineName) ?? "on")\(fb.usable == false ? " (not usable)" : "")" : "Off")
            }
            kv("Jingles", d?.tts?.jingle?.engine.map(engineName))
            recentTTS(d?.tts?.recentCalls ?? [])
        }

        Panel(title: "Jingle rotate", icon: "bell") {
            if let j = d?.llm?.jingleRotate {
                kv("Rotated by", j.owner)
                kv("One jingle every", j.ratio.map { "\($0) tracks" })
                kv("Tracks since last", j.tracksSinceJingle.map(String.init) ?? "—")
                if j.mixerRatioMatches == false {
                    warning("The mixer's ratio on disk doesn't match the setting.", Brand.warn)
                }
            }
        }

        Panel(title: "Library and Navidrome", icon: "music.note.house") {
            if let lib = d?.library {
                kv("Tracks", lib.total?.formatted())
                kv("Artists", lib.distinctArtists?.formatted())
                kv("Text embeddings", lib.withEmbedding?.formatted())
                kv("Audio embeddings", lib.withAudioEmbedding.map { $0 == 0 ? "None (heavy analyzer off)" : $0.formatted() })
                kv("Tags updated", model.clock.dayAndTime(lib.updatedAt?.date))
            }
            if let cov = d?.subsonic?.coverage {
                kv("Songs touched", "\(cov.distinctSongs ?? 0) of \((cov.libraryTotal ?? 0).formatted())")
            }
            ForEach(d?.subsonic?.endpoints ?? [], id: \.self) { e in
                HStack {
                    Text(e.endpoint ?? "").font(.caption.monospaced()).foregroundStyle(Brand.inkSoft)
                    Spacer()
                    Text("\(e.calls ?? 0) calls · \(Int(e.avgMs ?? 0)) ms\((e.errors ?? 0) > 0 ? " · \(e.errors!) errors" : "")")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle((e.errors ?? 0) > 0 ? Brand.warn : Brand.muted)
                }
            }
        }

        Panel(title: "Context and weather", icon: "cloud.sun") {
            if let c = d?.context {
                kv("Station time", [c.date?.dayLabel, c.clock?.display].compactMap { $0 }.joined(separator: " "))
                kv("Season", c.date?.season?.capitalized)
                if let w = c.weather {
                    kv("Weather", "\(w.condition?.capitalized ?? "—"), \(w.temp.map { "\(Int($0))°\(w.tempUnit ?? "")" } ?? "")")
                    kv("Location", w.location)
                }
                kv("Mood", c.dominantMood?.capitalized)
                kv("Festival", c.festival?.stringValue ?? "None")
            }
        }

        Panel(title: "Session and handover", icon: "person.2.wave.2") {
            if let s = d?.session {
                kv("Show", s.show?.name)
                kv("Host", s.persona?.name)
                kv("Started", model.clock.dayAndTime(s.startedAt?.date))
                kv("Programme plan", s.programme?.status)
                kv("Handoff aired", s.handoffAired.map { $0 ? "Yes" : "Not yet" })
            }
            kv("Boundary handoff", d?.boundaryHandoff == nil || d?.boundaryHandoff == .null ? "None pending" : "Pending")
        }

        Panel(title: "Containers", icon: "shippingbox", startOpen: model.bridgeContainers != nil) {
            if let h = model.system?.host {
                kv("Host", "\(h.cpus ?? 0) CPUs · load \(h.loadavg?.first.map { String(format: "%.2f", $0) } ?? "—") · \(bytes(h.memUsed)) of \(bytes(h.memTotal))")
                kv("Host up", h.uptime.map { Durations.short($0) })
            }
            if let station = model.bridgeContainers?.station {
                kv("Station, as the bridge sees it", station)
            }
            ForEach(containerRows, id: \.name) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(row.name).font(.footnote.monospaced()).foregroundStyle(Brand.ink)
                        Spacer()
                        if row.bridge?.state != nil {
                            Badge(text: stateLabel(row.bridge), systemImage: stateIcon(row.bridge), tint: stateTint(row.bridge))
                        }
                    }
                    Text(rowDetail(row))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Brand.inkSoft)
                }
                .accessibilityElement(children: .combine)
            }
            if model.system?.dockerAvailable == false {
                warning("Sub Wave's Docker stats are unavailable.", Brand.warn)
            }
            Text(model.bridgeContainers == nil
                 ? "CPU and memory from Sub Wave, running containers only. Set up the ops bridge to see stopped containers, health and uptime."
                 : "State, health and uptime from the ops bridge; CPU and memory from Sub Wave.")
                .font(.caption)
                .foregroundStyle(Brand.muted)
        }

        if let runpod = model.runpod {
            Panel(title: "RunPod voice endpoint", icon: "bolt.horizontal.circle", startOpen: runpod.ok != true || (runpod.workers?.unhealthy ?? 0) > 0) {
                if runpod.ok != true {
                    warning(runpod.error ?? "RunPod health check failed.", Brand.bad)
                }
                if let w = runpod.workers {
                    kv("Workers", "\(w.running ?? 0) running · \(w.idle ?? 0) idle · \(w.ready ?? 0) ready")
                    if (w.initializing ?? 0) > 0 { kv("Starting", "\(w.initializing ?? 0)") }
                    if (w.throttled ?? 0) > 0 { warning("\(w.throttled ?? 0) worker(s) throttled: no GPU capacity right now.", Brand.warn) }
                    if (w.unhealthy ?? 0) > 0 { warning("\(w.unhealthy ?? 0) worker(s) unhealthy.", Brand.bad) }
                    if (w.running ?? 0) + (w.idle ?? 0) + (w.ready ?? 0) == 0 {
                        Text("No warm workers: the next line will wait for a cold start.").font(.caption).foregroundStyle(Brand.inkSoft)
                    }
                }
                if let j = runpod.jobs {
                    kv("Jobs", "\(j.inQueue ?? 0) queued · \(j.inProgress ?? 0) running")
                    kv("Completed / failed", "\(j.completed ?? 0) / \(j.failed ?? 0)\((j.retried ?? 0) > 0 ? " · \(j.retried!) retried" : "")")
                }
                kv("Endpoint", runpod.endpointId)
                kv("Checked", model.clock.time(runpod.checkedAt?.date))
            }
        }

        if let report = model.lastReport {
            Panel(title: "Last Doctor report", icon: "list.bullet.clipboard") {
                Text("Run \(model.clock.dayAndTime(report.t?.date))").font(.caption).foregroundStyle(Brand.muted)
                ForEach(report.sections ?? [], id: \.self) { DoctorSectionView(section: $0) }
            }
        }

        Card(title: "Liquidsoap log", systemImage: "text.alignleft") {
            let lines = (d?.liquidsoapLog ?? "").split(separator: "\n").map(String.init)
            if lines.isEmpty {
                QuietText(d == nil ? "Loading…" : "Empty.")
            } else {
                Text(lines.suffix(4).joined(separator: "\n"))
                    .font(.caption2.monospaced())
                    .foregroundStyle(Brand.inkSoft)
                    .lineLimit(8)
                NavigationLink {
                    LogView(lines: lines)
                } label: {
                    Label("All \(lines.count) lines", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                }
                .tint(Brand.pink)
            }
        }

        ActionLogCard(log: model.log, clock: model.clock)

        if !model.bridgeAudit.isEmpty {
            Panel(title: "Bridge audit log", icon: "list.bullet.rectangle") {
                ForEach(model.bridgeAudit, id: \.self) { e in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Image(systemName: e.ok == nil ? "arrow.right.circle" : e.ok == true ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .foregroundStyle(e.ok == nil ? Brand.muted : e.ok == true ? Brand.good : Brand.bad)
                            Text("\(e.action ?? "") \(e.target ?? "")").font(.caption.weight(.semibold)).foregroundStyle(Brand.ink).lineLimit(1)
                            Spacer()
                            Text(model.clock.dayAndTime(e.t?.date)).font(.caption2).foregroundStyle(Brand.muted)
                        }
                        if let detail = e.detail { Text(detail).font(.caption2).foregroundStyle(Brand.inkSoft) }
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("Every bridge action from any client, kept on Docker1.").font(.caption).foregroundStyle(Brand.muted)
            }
        }
    }

    // MARK: Containers

    private struct ContainerRow {
        var name: String
        var bridge: BridgeContainer?
        var stats: SystemResponse.Container?
    }

    /// The bridge's seven (including stopped ones), plus anything else /system reports.
    private var containerRows: [ContainerRow] {
        let stats = model.system?.containers ?? []
        var rows = (model.bridgeContainers?.containers ?? []).map { b in
            ContainerRow(name: b.name, bridge: b, stats: stats.first { $0.name == b.name })
        }
        for s in stats where !rows.contains(where: { $0.name == s.name }) {
            rows.append(ContainerRow(name: s.name ?? "?", bridge: nil, stats: s))
        }
        return rows
    }

    private func rowDetail(_ row: ContainerRow) -> String {
        var parts: [String] = []
        if let up = row.bridge?.uptimeSeconds { parts.append("up \(Durations.short(up))") }
        if let s = row.stats { parts.append("\(String(format: "%.1f", s.cpuPct ?? 0))% CPU · \(bytes(s.memUsed))") }
        if let restarts = row.bridge?.restartCount, restarts > 0 { parts.append("\(restarts) restarts") }
        if let error = row.bridge?.error { parts.append(error) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private func stateLabel(_ b: BridgeContainer?) -> String {
        guard let b else { return "" }
        if b.state == "missing" { return "Not found" }
        if let health = b.health, b.running == true { return health.capitalized }
        return (b.state ?? "unknown").capitalized
    }

    private func stateIcon(_ b: BridgeContainer?) -> String {
        guard let b, b.running == true else { return "xmark.octagon" }
        return b.health == "unhealthy" ? "exclamationmark.triangle" : "checkmark.circle"
    }

    private func stateTint(_ b: BridgeContainer?) -> Color {
        guard let b, b.running == true else { return Brand.bad }
        switch b.health {
        case "unhealthy": return Brand.bad
        case "starting": return Brand.warn
        default: return Brand.good
        }
    }

    // MARK: Pieces

    private func recentLLM(_ calls: [DebugResponse.LLM.Call]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if !calls.isEmpty { subhead("Recent calls") }
            ForEach(calls.prefix(6), id: \.self) { c in
                HStack {
                    Image(systemName: c.ok == false ? "xmark.octagon.fill" : "checkmark.circle")
                        .foregroundStyle(c.ok == false ? Brand.bad : Brand.muted)
                        .font(.caption)
                    Text(c.kind ?? "").font(.caption).foregroundStyle(Brand.inkSoft)
                    Spacer()
                    Text(ms(c.ms)).font(.caption.monospacedDigit()).foregroundStyle(Brand.muted)
                }
            }
        }
    }

    private func recentTTS(_ calls: [DebugResponse.TTS.Call]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if !calls.isEmpty { subhead("Recent calls") }
            ForEach(calls.prefix(6), id: \.self) { c in
                HStack {
                    Image(systemName: c.fellBack == true ? "arrow.uturn.down.circle.fill" : c.ok == false ? "xmark.octagon.fill" : "checkmark.circle")
                        .foregroundStyle(c.fellBack == true ? Brand.warn : c.ok == false ? Brand.bad : Brand.muted)
                        .font(.caption)
                    Text("\(c.kind ?? "") · \(c.engine.map(engineName) ?? "")").font(.caption).foregroundStyle(Brand.inkSoft).lineLimit(1)
                    Spacer()
                    Text(ms(c.ms)).font(.caption.monospacedDigit()).foregroundStyle(Brand.muted)
                }
            }
        }
    }

    private func subhead(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(Brand.muted).padding(.top, 4)
    }

    private func kv(_ key: String, _ value: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key).font(.footnote).foregroundStyle(Brand.muted)
            Spacer(minLength: 12)
            Text(value?.isEmpty == false ? value! : "—")
                .font(.footnote)
                .foregroundStyle(Brand.ink)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func warning(_ text: String, _ tint: Color) -> some View {
        Label(text, systemImage: tint == Brand.bad ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(tint)
    }

    private func onOff(_ v: Bool?) -> String? { v.map { $0 ? "On" : "Off" } }

    private func engineName(_ engine: String) -> String {
        switch engine {
        case "remote": "RunPod"
        case "cloud": "ElevenLabs"
        case "piper": "Piper"
        default: engine
        }
    }

    private func ms(_ value: Double?) -> String {
        guard let value else { return "—" }
        return value < 10_000 ? "\(Int(value)) ms" : Durations.short(value / 1000)
    }

    private func bytes(_ value: Double?) -> String {
        guard let value else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }
}

/// A collapsible card.
private struct Panel<Content: View>: View {
    var title: String
    var icon: String
    var startOpen = false
    @ViewBuilder var content: Content
    @State private var open: Bool?

    var body: some View {
        Card {
            DisclosureGroup(isExpanded: Binding(get: { open ?? startOpen }, set: { open = $0 })) {
                VStack(alignment: .leading, spacing: 6) { content }
                    .padding(.top, 8)
            } label: {
                Label(title, systemImage: icon)
                    .font(.headline)
                    .foregroundStyle(Brand.inkSoft)
            }
            .tint(Brand.inkSoft)
        }
    }
}

/// The full Liquidsoap log: monospace, searchable, selectable, copyable.
struct LogView: View {
    var lines: [String]
    @State private var query = ""
    @State private var copied = false

    private var shown: [String] {
        query.isEmpty ? lines : lines.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.caption2.monospaced())
                        .foregroundStyle(line.contains("[error]") || line.contains(":1]") ? Brand.bad
                                         : line.contains(":2]") ? Brand.warn : Brand.inkSoft)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)
        }
        .brandScreen()
        .navigationTitle("Liquidsoap log")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Filter lines")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = shown.joined(separator: "\n")
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            }
        }
        .sensoryFeedback(.success, trigger: copied)
    }
}

/// Every ladder action taken from this phone, newest first.
private struct ActionLogCard: View {
    let log: ActionLog
    var clock: StationClock

    var body: some View {
        Card(title: "Action log (this phone)", systemImage: "clock.arrow.circlepath") {
            if log.entries.isEmpty {
                QuietText("No actions taken from this phone yet.")
            }
            ForEach(log.entries.prefix(10)) { e in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Image(systemName: e.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(e.ok ? Brand.good : Brand.bad)
                        Text(e.action).font(.footnote.weight(.semibold)).foregroundStyle(Brand.ink)
                        Spacer()
                        Text(clock.dayAndTime(e.at)).font(.caption).foregroundStyle(Brand.muted)
                    }
                    Text(e.detail).font(.caption).foregroundStyle(Brand.inkSoft)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
