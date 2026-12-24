import SwiftUI

struct ProducerView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AdminAccess.self) private var access
    @Environment(AppLock.self) private var lock
    @Environment(\.scenePhase) private var scenePhase

    let model: ProducerModel
    let jingles: JingleCueModel
    var openSettings: () -> Void

    @State private var sheet: Sheet?
    @State private var confirmEnd = false
    @State private var endError: String?

    enum Sheet: String, Identifiable {
        case skip, pickNext, takeover
        var id: String { rawValue }
    }

    private var pollingKey: String? {
        guard scenePhase == .active, lock.isUnlocked else { return nil }
        return settings.apiBaseURL.absoluteString
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    AdminBanner(openSettings: openSettings)
                    if let override = model.schedule?.override, let ends = override.expiresAt?.date, ends > .now {
                        takeoverBanner(override, ends: ends)
                    }
                    if let error = model.loadError {
                        Label(error, systemImage: "wifi.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(Brand.amber)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                        ProducerTile(title: "Skip", detail: model.state?.current?.title.map { "Now: \($0)" } ?? "Skip the current track",
                                     systemImage: "forward.end.fill", tint: Brand.pink) { sheet = .skip }
                        ProducerTile(title: "Pick next", detail: "Choose from five",
                                     systemImage: "square.grid.2x2.fill", tint: Brand.violet) { sheet = .pickNext }
                    }
                    ProducerTile(title: "Takeover", detail: "Put a show on air now",
                                 systemImage: "bolt.fill", tint: Brand.amber, wide: true) { sheet = .takeover }
                    JingleCard(model: jingles)
                }
                .disabled(!access.canPoll)
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable {
                async let station: Void = model.refresh()
                async let pads: Void = jingles.reloadPads()
                _ = await (station, pads)
            }
            .brandScreen()
            .navigationTitle("Producer")
        }
        .task(id: pollingKey) {
            guard pollingKey != nil else { return }
            await model.run()
        }
        .task(id: pollingKey.map { "\($0)|\(access.canPoll(needing: .read))" }) {
            guard pollingKey != nil, access.canPoll(needing: .read) else { return }
            await jingles.run()
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .skip: SkipSheet(model: model)
            case .pickNext: PickNextSheet(model: model)
            case .takeover: TakeoverSheet(model: model)
            }
        }
    }

    private func takeoverBanner(_ override: ScheduleOverride, ends: Date) -> some View {
        Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Takeover live", systemImage: "bolt.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Brand.amber)
                    Text(model.showName(id: override.showId))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Brand.ink)
                    Text("\(Text(timerInterval: Date.now...ends, countsDown: true)) left · ends \(model.clock.time(ends))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Brand.inkSoft)
                }
                Spacer()
            }
            if let track = model.currentTrackEnd,
               let over = TakeoverTiming.overrun(trackEndsAt: track.endsAt, takeoverEndsAt: ends) {
                Label {
                    Text("“\(track.title ?? "The current track")” runs until \(model.clock.time(track.endsAt)), so this show carries on about \(Durations.short(over)) past its end. Takeovers only change at track boundaries.")
                } icon: {
                    Image(systemName: "clock.badge.exclamationmark")
                }
                .font(.footnote)
                .foregroundStyle(Brand.amber)
            }
            Button(role: .destructive) {
                confirmEnd = true
            } label: {
                Text("End takeover").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(Brand.bad)
            if let endError {
                Text(endError).font(.footnote).foregroundStyle(Brand.amber)
            }
        }
        .confirmationDialog("End the takeover?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End takeover", role: .destructive) {
                Task { endError = await model.endTakeover()?.message }
            }
        } message: {
            Text("The scheduled show returns at the next track boundary.")
        }
    }
}

/// A large, high-contrast, thumb-friendly action tile.
struct ProducerTile: View {
    var title: String
    var detail: String
    var systemImage: String
    var tint: Color
    var wide = false
    var action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(tint)
                Spacer(minLength: 0)
                Text(title)
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(Brand.ink)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Brand.inkSoft)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: wide ? 120 : 170, alignment: .leading)
            .background(Brand.indigo, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(tint.opacity(0.7), lineWidth: 2))
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .accessibilityHint(detail)
    }
}

// MARK: - Skip

private struct SkipSheet: View {
    let model: ProducerModel
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @State private var working = false
    @State private var outcome: Result<SkipResponse, SubWaveError>?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                if let outcome {
                    result(outcome)
                } else {
                    confirm
                }
                Spacer()
            }
            .padding(20)
            .brandScreen()
            .navigationTitle("Skip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(outcome == nil ? "Cancel" : "Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .sensoryFeedback(trigger: outcome.map { if case .success = $0 { true } else { false } }) { _, ok in
            ok.map { $0 ? SensoryFeedback.success : SensoryFeedback.error }
        }
    }

    @ViewBuilder private var confirm: some View {
        if let current = model.state?.current {
            Text("Now playing").font(.caption).foregroundStyle(Brand.muted)
            HStack(spacing: 12) {
                CoverArt(url: settings.coverURL(current.subsonicID), size: 64)
                VStack(alignment: .leading) {
                    Text(current.title ?? "—").font(.headline).foregroundStyle(Brand.ink)
                    Text(current.artist ?? "").font(.subheadline).foregroundStyle(Brand.inkSoft)
                }
            }
        }
        Text(model.afterSkipLine).font(.subheadline).foregroundStyle(Brand.inkSoft)
        Button {
            working = true
            Task {
                outcome = await model.skip()
                working = false
            }
        } label: {
            Label(working ? "Skipping…" : "Skip now", systemImage: "forward.end.fill")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.borderedProminent)
        .tint(Brand.pink)
        .disabled(working)
    }

    @ViewBuilder private func result(_ outcome: Result<SkipResponse, SubWaveError>) -> some View {
        switch outcome {
        case .success(let r):
            Label("Skipped", systemImage: "checkmark.circle.fill").font(.title3.weight(.bold)).foregroundStyle(Brand.good)
            if let current = model.state?.current {
                Text("Now playing: \(current.title ?? "—")\(current.artist.map { " · \($0)" } ?? "")")
                    .foregroundStyle(Brand.ink)
            }
            if r.autoPlaylistMayFill {
                Label("The DJ's pick wasn't ready, so the auto playlist may fill this slot.", systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(Brand.amber)
            }
        case .failure(let error):
            Label("Skip failed", systemImage: "xmark.octagon.fill").font(.title3.weight(.bold)).foregroundStyle(Brand.bad)
            Text(error.message).foregroundStyle(Brand.inkSoft)
        }
    }
}

// MARK: - Takeover

private struct TakeoverSheet: View {
    let model: ProducerModel
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @State private var chosen: Choice?

    struct Choice: Hashable {
        var showId: String?
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    showTile(name: "Default programming", topic: "Whatever the grid would play without a show", persona: nil) {
                        chosen = Choice(showId: nil)
                    }
                    ForEach(model.schedule?.shows ?? [], id: \.self) { show in
                        showTile(name: show.name ?? "Untitled", topic: show.topic, persona: model.persona(id: show.personaId)) {
                            chosen = Choice(showId: show.id)
                        }
                    }
                }
                .padding(16)
            }
            .brandScreen()
            .navigationTitle("Takeover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .navigationDestination(item: $chosen) { choice in
                TakeoverDurationView(model: model, showId: choice.showId) { dismiss() }
            }
        }
    }

    private func showTile(name: String, topic: String?, persona: Persona?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if let persona {
                        PersonaAvatar(url: persona.avatar.map(settings.apiURL), name: persona.name, size: 36)
                    } else {
                        Image(systemName: "calendar").font(.title2).foregroundStyle(Brand.amber).frame(width: 42, height: 42)
                    }
                    Spacer()
                }
                Text(name).font(.headline).foregroundStyle(Brand.ink).multilineTextAlignment(.leading)
                if let persona { Text("with \(persona.name ?? "")").font(.caption).foregroundStyle(Brand.pink) }
                if let topic, !topic.isEmpty {
                    Text(topic).font(.caption).foregroundStyle(Brand.muted).lineLimit(3).multilineTextAlignment(.leading)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .background(Brand.indigo, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Brand.indigoRaised))
        }
        .buttonStyle(.plain)
    }
}

private struct TakeoverDurationView: View {
    let model: ProducerModel
    let showId: String?
    var done: () -> Void

    enum Length: Hashable {
        case minutes(Int)
        case untilScheduleChange
        case custom
    }

    @State private var length: Length?
    @State private var customMinutes = 90
    @State private var working = false
    @State private var outcome: Result<ScheduleOverride?, SubWaveError>?
    @State private var confirmSkip = false
    @State private var skipping = false
    @State private var skipOutcome: Result<SkipResponse, SubWaveError>?

    private var minutes: Int? {
        switch length {
        case .minutes(let m)?: m
        case .custom?: customMinutes
        default: nil
        }
    }

    /// When the takeover would expire if requested now.
    private var previewExpiry: Date? {
        if let minutes { return Date.now.addingTimeInterval(Double(minutes) * 60) }
        if length == .untilScheduleChange { return model.nextChange?.expiresAt?.date }
        return nil
    }

    @ViewBuilder private var timingWarning: some View {
        if outcome == nil, let expiry = previewExpiry, let track = model.currentTrackEnd {
            let title = track.title.map { "“\($0)”" } ?? "The current track"
            switch TakeoverTiming.start(trackEndsAt: track.endsAt, expiresAt: expiry) {
            case .onTime:
                EmptyView()
            case .delayed(let startsAt, let airtime):
                warning("\(title) plays until \(model.clock.time(startsAt)), so the takeover starts then and gets about \(Durations.short(airtime)) on air, not the full window. The clock starts now.")
            case .neverAirs(let trackEndsAt):
                warning("\(title) plays until \(model.clock.time(trackEndsAt)), after this takeover would end at \(model.clock.time(expiry)). It would never go on air. Choose a longer takeover, or skip the track first.")
                Button {
                    confirmSkip = true
                } label: {
                    Label(skipping ? "Skipping…" : "Skip this track first", systemImage: "forward.end.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(Brand.pink)
                .disabled(skipping)
                .confirmationDialog("Skip \(title)?", isPresented: $confirmSkip, titleVisibility: .visible) {
                    Button("Skip now", role: .destructive) { skipCurrent() }
                } message: {
                    Text("\(model.afterSkipLine) The timing is checked again before you start the takeover.")
                }
            }
        }
        skipReport
    }

    @ViewBuilder private var skipReport: some View {
        switch skipOutcome {
        case .success(let r)?:
            Label("Skipped. Now playing: \(model.state?.current?.title ?? "—").", systemImage: "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(Brand.good)
            if r.autoPlaylistMayFill {
                warning("The DJ's pick wasn't ready, so the auto playlist may fill this slot.")
            }
        case .failure(let error)?:
            Label("Skip failed: \(error.message)", systemImage: "xmark.octagon.fill")
                .font(.footnote)
                .foregroundStyle(Brand.bad)
        case nil:
            EmptyView()
        }
    }

    private func skipCurrent() {
        skipping = true
        Task {
            skipOutcome = await model.skip()
            skipping = false
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "clock.badge.exclamationmark")
            .font(.footnote)
            .foregroundStyle(Brand.amber)
    }

    var body: some View {
        Form {
            Section {
                ForEach([60, 120, 180, 240], id: \.self) { m in
                    option("\(m / 60) h", .minutes(m))
                }
                option("Until the schedule changes", .untilScheduleChange)
                option("Custom", .custom)
                if length == .custom {
                    Stepper(value: $customMinutes, in: 15...720, step: 15) {
                        LabeledContent("Length", value: Durations.short(Double(customMinutes * 60)))
                    }
                }
            } header: {
                Text(model.showName(id: showId))
            } footer: {
                Text("It starts at the next track boundary and replaces any takeover already running.")
            }

            Section {
                timingWarning
            }

            Section {
                Button {
                    working = true
                    Task {
                        outcome = await model.startTakeover(showId: showId, minutes: minutes)
                        working = false
                    }
                } label: {
                    Label(working ? "Starting…" : "Start takeover", systemImage: "bolt.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(length == nil || working || outcome != nil)
                .tint(Brand.amber)

                switch outcome {
                case .success(let override)?:
                    Label("On its way. Ends \(model.clock.time(override?.expiresAt?.date)).", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Brand.good)
                    Button("Done", action: done)
                case .failure(let error)?:
                    Label(error.message, systemImage: "xmark.octagon.fill").foregroundStyle(Brand.bad)
                case nil:
                    EmptyView()
                }
            }
        }
        .brandScreen()
        .navigationTitle("How long?")
        .sensoryFeedback(trigger: outcome.map { if case .success = $0 { true } else { false } }) { _, ok in
            ok.map { $0 ? SensoryFeedback.success : SensoryFeedback.error }
        }
        .sensoryFeedback(trigger: skipOutcome.map { if case .success = $0 { true } else { false } }) { _, ok in
            ok.map { $0 ? SensoryFeedback.success : SensoryFeedback.error }
        }
    }

    private func option(_ title: String, _ value: Length) -> some View {
        Button {
            length = value
        } label: {
            HStack {
                Text(title).foregroundStyle(Brand.ink)
                Spacer()
                if length == value { Image(systemName: "checkmark").foregroundStyle(Brand.pink) }
            }
        }
        .disabled(outcome != nil)
    }
}
