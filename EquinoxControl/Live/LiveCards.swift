import SwiftUI

// MARK: - Status strip

struct StatusStrip: View {
    var model: LiveModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            badges
            if case .unreachable(let message) = model.status {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Brand.inkSoft)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var badges: some View {
        FlowLayout(spacing: 8) {
            switch model.status {
            case .unknown:
                Badge(text: "Connecting…", systemImage: "antenna.radiowaves.left.and.right", tint: Brand.muted)
            case .restarting:
                Badge(text: "Controller restarting", systemImage: "arrow.clockwise", tint: Brand.amber)
            case .unreachable:
                Badge(text: "Unreachable", systemImage: "wifi.exclamationmark", tint: Brand.bad)
            case .ok:
                EmptyView()
            }

            if let online = model.nowPlaying?.streamOnline {
                online
                    ? Badge(text: "On air", systemImage: "dot.radiowaves.left.and.right", tint: Brand.good)
                    : Badge(text: "Off air", systemImage: "antenna.radiowaves.left.and.right.slash", tint: Brand.bad)
            }
            switch model.djPause {
            case .streamIdle:
                Badge(text: "Paused, nobody listening", systemImage: "pause.circle", tint: Brand.amber)
            case .noListeners:
                Badge(text: "DJ paused, nobody listening", systemImage: "pause.circle", tint: Brand.amber)
            case .probablyNoListeners:
                Badge(text: "DJ probably paused, nobody listening", systemImage: "pause.circle", tint: Brand.amber)
            case .none:
                EmptyView()
            }
            if model.state?.musicStarved == true {
                let since = model.state?.musicStarvedSince.map { " since \(model.clock.time($0.date))" } ?? ""
                Badge(text: "Emergency loop\(since)", systemImage: "exclamationmark.octagon", tint: Brand.bad)
            }
            if let listeners = model.nowPlaying?.listeners, let current = listeners.current {
                let peak = listeners.peak.map { " · peak \($0)" } ?? ""
                Badge(text: "\(current) listening\(peak)", systemImage: "headphones", tint: Brand.violet)
            }
            if let takeover = model.takeover, let ends = takeover.expiresAt?.date {
                TakeoverBadge(ends: ends)
            }
        }
    }
}

private struct TakeoverBadge: View {
    var ends: Date

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "bolt.fill").imageScale(.small)
            Text("Takeover · \(Text(timerInterval: Date.now...max(ends, .now), countsDown: true)) left")
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(Brand.ink)
        .background(Brand.pink.opacity(0.35), in: Capsule())
        .overlay(Capsule().strokeBorder(Brand.pink, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Show card

struct ShowCard: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AdminAccess.self) private var access
    var model: LiveModel

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 14) {
                let show = model.nowPlaying?.activeShow
                PersonaAvatar(
                    url: show?.persona?.avatar.map(settings.apiURL),
                    name: show?.persona?.name ?? model.nowPlaying?.dj?.name,
                    size: 56
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(showName)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Brand.ink)
                    if let host = show?.persona?.name ?? model.nowPlaying?.dj?.name {
                        Text(hostLine(host: host, guests: show?.guests ?? []))
                            .font(.subheadline)
                            .foregroundStyle(Brand.inkSoft)
                    }
                    if let topic = model.nowPlaying?.context?.activeShow?.topic, !topic.isEmpty {
                        Text(topic)
                            .font(.footnote)
                            .foregroundStyle(Brand.muted)
                            .lineLimit(3)
                    }
                }
                Spacer(minLength: 0)
            }

            if let guests = model.nowPlaying?.activeShow?.guests, !guests.isEmpty {
                HStack(spacing: 8) {
                    ForEach(guests, id: \.self) { guest in
                        PersonaAvatar(url: guest.avatar.map(settings.apiURL), name: guest.name, size: 30)
                    }
                }
            }

            Divider().overlay(Brand.indigoRaised)

            HStack {
                slotTimer
                Spacer()
                if model.state?.pickerBusy == true {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).tint(Brand.amber)
                        Text("Picking…").font(.caption).foregroundStyle(Brand.amber)
                    }
                    .accessibilityElement(children: .combine)
                }
            }

            if let ends = model.takeover?.expiresAt?.date, let track = model.currentTrackEnd,
               let over = TakeoverTiming.overrun(trackEndsAt: track.endsAt, takeoverEndsAt: ends) {
                Label("The current track runs until \(model.clock.time(track.endsAt)), so this takeover overruns by about \(Durations.short(over)).",
                      systemImage: "clock.badge.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(Brand.amber)
            }

            FlowLayout(spacing: 8) {
                if model.state?.autoPick == true, model.djPause != .none {
                    Badge(text: "AI picking paused", systemImage: "pause.circle", tint: Brand.amber)
                } else {
                    toggleBadge("AI picking", on: model.state?.autoPick)
                }
                toggleBadge("DJ links", on: model.state?.autoLink)
            }
        }
    }

    private var showName: String {
        if let takeover = model.takeover, takeover.showId == nil { return "Default programming" }
        return model.nowPlaying?.activeShow?.name ?? model.nowPlaying?.session?.show ?? "—"
    }

    private func hostLine(host: String, guests: [PersonaRef]) -> String {
        let names = guests.compactMap(\.name)
        return names.isEmpty ? "with \(host)" : "with \(host) and \(names.formatted())"
    }

    @ViewBuilder private var slotTimer: some View {
        let label = model.takeover == nil ? "Slot ends in" : "Takeover ends in"
        if let end = model.slotEndsAt, end > .now {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption).foregroundStyle(Brand.muted)
                Text(timerInterval: Date.now...end, countsDown: true)
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Brand.ink)
            }
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption).foregroundStyle(Brand.muted)
                Text(access.canPoll ? "—" : "Needs this phone paired")
                    .font(.subheadline)
                    .foregroundStyle(Brand.inkSoft)
            }
        }
    }

    private func toggleBadge(_ name: String, on: Bool?) -> some View {
        switch on {
        case true?: Badge(text: "\(name) on", systemImage: "checkmark.circle", tint: Brand.good)
        case false?: Badge(text: "\(name) off", systemImage: "xmark.circle", tint: Brand.amber)
        case nil: Badge(text: "\(name) —", tint: Brand.muted)
        }
    }
}

// MARK: - Now playing

struct NowPlayingCard: View {
    @Environment(AppSettings.self) private var settings
    var model: LiveModel

    var body: some View {
        Card(title: "Now playing", systemImage: "waveform") {
            if let track = model.nowPlaying?.nowPlaying {
                HStack(alignment: .top, spacing: 14) {
                    CoverArt(url: settings.coverURL(track.subsonicID), size: 112)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title ?? "Unknown title")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Brand.ink)
                        Text(track.artist ?? "Unknown artist")
                            .font(.headline)
                            .foregroundStyle(Brand.inkSoft)
                        Text([track.album, track.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(Brand.muted)
                    }
                    Spacer(minLength: 0)
                }

                progress(for: track)

                FlowLayout(spacing: 6) {
                    if let current = matchingCurrent(track) {
                        SourceBadge(item: current)
                        if let block = current.block {
                            Badge(text: block.label ?? "Block", systemImage: "square.stack", tint: Brand.violet)
                        }
                        if current.stemSeam == true {
                            Badge(text: "Stem blend", systemImage: "waveform.path", tint: Brand.pink)
                        }
                    }
                    if let genre = track.genre { Badge(text: genre, tint: Brand.indigoRaised) }
                    if let bpm = track.bpm { Badge(text: "\(Int(bpm.rounded())) BPM", tint: Brand.indigoRaised) }
                    if let key = track.musicalKey { Badge(text: "Key \(key)", tint: Brand.indigoRaised) }
                    if let energy = track.energy { Badge(text: "\(energy.capitalized) energy", tint: Brand.indigoRaised) }
                    ForEach(track.moods ?? [], id: \.self) { Badge(text: $0, tint: Brand.indigoRaised) }
                }

                if let next = model.state?.nextTransition, !next.isEmpty {
                    Label("Next transition: \(next)", systemImage: "arrow.triangle.merge")
                        .font(.footnote)
                        .foregroundStyle(Brand.inkSoft)
                }
            } else {
                QuietText(model.status == .unknown ? "Loading…" : "Nothing reported as playing.")
            }
        }
    }

    /// `/state.current`, when it's the same track as `/now-playing`.
    private func matchingCurrent(_ track: NowPlayingTrack) -> QueueItem? {
        guard let current = model.state?.current else { return nil }
        if let a = current.subsonicID, let b = track.subsonicID, a != b { return nil }
        return current
    }

    @ViewBuilder private func progress(for track: NowPlayingTrack) -> some View {
        // The operator view is the live edge, so `bufferSeconds` isn't subtracted.
        if let duration = track.duration, duration > 0,
           let started = matchingCurrent(track)?.startedAt?.date {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let elapsed = min(max(0, context.date.timeIntervalSince(started)), duration)
                VStack(spacing: 4) {
                    ProgressView(value: elapsed, total: duration)
                        .tint(Brand.pink)
                    HStack {
                        Text(Durations.clock(elapsed))
                        Spacer()
                        Text("-" + Durations.clock(duration - elapsed))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Brand.muted)
                }
                .accessibilityElement()
                .accessibilityLabel("Progress")
                .accessibilityValue("\(Durations.clock(elapsed)) of \(Durations.clock(duration))")
            }
        }
    }
}

struct SourceBadge: View {
    var item: QueueItem

    var body: some View {
        switch item.source {
        case .ai?: Badge(text: "AI pick", systemImage: "sparkles", tint: Brand.violet)
        case .auto?: Badge(text: "Auto playlist", systemImage: "shuffle", tint: Brand.muted)
        case .request?: Badge(text: requested("Request"), systemImage: "person.wave.2", tint: Brand.pink)
        case .studio?: Badge(text: "Studio", systemImage: "slider.horizontal.3", tint: Brand.amber)
        case .block?: Badge(text: "Block", systemImage: "square.stack", tint: Brand.violet)
        case .other(let raw)?: Badge(text: raw, tint: Brand.muted)
        case nil:
            if item.requestedBy != nil {
                Badge(text: requested("Request"), systemImage: "person.wave.2", tint: Brand.pink)
            }
        }
    }

    private func requested(_ label: String) -> String {
        guard let by = item.requestedBy, !by.isEmpty else { return label }
        return "\(label) · \(by)"
    }
}

// MARK: - Why this track

struct WhyPanel: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AdminAccess.self) private var access
    @Environment(NetworkMonitor.self) private var network
    @Environment(AppLock.self) private var lock
    @Environment(\.scenePhase) private var scenePhase
    var model: LiveModel
    @State private var showDebug = false

    var body: some View {
        Card(title: "Why this track", systemImage: "questionmark.bubble") {
            if let source = sourceExplanation {
                Label(source, systemImage: sourceIcon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.amber)
            }

            let notes = model.pickNotes
            if notes.current.isEmpty {
                QuietText(isAIPick ? "No picker notes for this track in the recent log." : "No picker notes: the DJ didn't choose this track.")
            }
            ForEach(notes.current, id: \.self) { note($0) }

            if !notes.upcoming.isEmpty {
                section("For Up next")
                ForEach(notes.upcoming.prefix(2), id: \.self) { note($0) }
            }
            if !notes.earlier.isEmpty {
                section("Earlier picks")
                ForEach(notes.earlier.prefix(isAIPick ? 2 : 3), id: \.self) { note($0, dimmed: true) }
            }

            DisclosureGroup(isExpanded: $showDebug) {
                debugDetail.padding(.top, 8)
            } label: {
                Text("Intent and intro script")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.inkSoft)
            }
            .tint(Brand.inkSoft)
        }
    }

    private var current: QueueItem? { model.state?.current }

    private var isAIPick: Bool { current?.source == .ai || current?.source == nil }

    /// Said first when the DJ didn't choose this track.
    private var sourceExplanation: String? {
        switch current?.source {
        case .auto?:
            switch model.djPause {
            case .streamIdle, .noListeners:
                return "Auto playlist: AI picking is paused because nobody's listening"
            case .probablyNoListeners:
                return "Auto playlist: AI picking is probably paused because nobody's listening"
            case .none:
                return model.state?.autoPick == false
                    ? "Auto playlist: AI picking is switched off"
                    : "Auto playlist fallback"
            }
        case .request?:
            return current?.requestedBy.map { "Listener request from \($0)" } ?? "Listener request"
        case .studio?:
            return "Queued from the studio"
        case .block?:
            return "Part of the block \(current?.block?.label ?? "")".trimmingCharacters(in: .whitespaces)
        case .other(let raw)?:
            return "Source: \(raw)"
        case .ai?, nil:
            return nil
        }
    }

    private var sourceIcon: String {
        current?.source == .auto ? "shuffle" : "info.circle"
    }

    private func section(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Brand.muted)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func note(_ entry: DJLogEntry, dimmed: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(entry.kind ?? "").font(.caption.weight(.semibold)).foregroundStyle(dimmed ? Brand.muted : Brand.amber)
                Spacer()
                Text(model.clock.time(entry.t?.date)).font(.caption).foregroundStyle(Brand.muted)
            }
            Text(entry.message ?? "").font(.subheadline).foregroundStyle(dimmed ? Brand.inkSoft : Brand.ink)
            if let reason = entry.meta?["reason"]?.stringValue {
                Text(reason).font(.footnote).foregroundStyle(dimmed ? Brand.muted : Brand.inkSoft)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var debugAllowed: Bool {
        access.canPoll && (!network.isExpensive || settings.debugOnCellular)
    }

    /// The `/debug` loop runs only while this is non-nil.
    private var debugLoopKey: Double? {
        scenePhase == .active && lock.isUnlocked ? settings.debugPollSeconds : nil
    }

    @ViewBuilder private var debugDetail: some View {
        if !access.canPoll {
            QuietText("Needs this phone paired.")
        } else if !debugAllowed {
            QuietText("Paused on cellular: /debug is about 1.2 MB per call. You can allow it in Settings.")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if let current = model.debug?.queue?.current {
                    let matches = current.title == model.nowPlaying?.nowPlaying?.title
                    if !matches, let title = current.title {
                        Text("For “\(title)” (the queue has moved on)")
                            .font(.caption).foregroundStyle(Brand.amber)
                    }
                    labelled("Intent", current.intent)
                    labelled("Intro script", current.introScript)
                } else if let error = model.debugError {
                    QuietText(error)
                } else {
                    ProgressView().tint(Brand.inkSoft)
                }
            }
            .task(id: debugLoopKey) {
                guard debugLoopKey != nil else { return }
                await model.runDebug()
            }
        }
    }

    private func labelled(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(Brand.muted)
            Text(value?.isEmpty == false ? value! : "None")
                .font(.subheadline)
                .foregroundStyle(value?.isEmpty == false ? Brand.ink : Brand.muted)
                .textSelection(.enabled)
        }
    }
}
