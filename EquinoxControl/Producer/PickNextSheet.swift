import SwiftUI

/// "Pick next from 5" (spec §5.2 item 2, flow in §4.2).
struct PickNextSheet: View {
    @Bindable var model: ProducerModel
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings

    @State private var selected: LibraryTrack?
    @State private var pendingPlayNow: Bool?
    @State private var working = false
    @State private var result: PickNextResult?

    var body: some View {
        NavigationStack {
            Group {
                if let result {
                    PickNextResultView(result: result, clock: model.clock)
                } else {
                    chooser
                }
            }
            .brandScreen()
            .navigationTitle(result == nil ? "Pick next" : "Done")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(result == nil ? "Cancel" : "Close") { dismiss() }.disabled(working)
                }
            }
        }
        .interactiveDismissDisabled(working)
        .task {
            await model.checkSoundsLike()
            if model.candidates.isEmpty { await model.loadCandidates() }
        }
        .sensoryFeedback(trigger: result?.succeeded) { _, ok in
            ok.map { $0 ? SensoryFeedback.success : SensoryFeedback.error }
        }
    }

    // MARK: Chooser

    private var chooser: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Source", selection: $model.source) {
                        ForEach(model.availableSources) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: model.source) {
                        selected = nil
                        Task { await model.loadCandidates() }
                    }

                    if let why = model.soundsLikeUnavailable {
                        Text("Sounds like this is unavailable: \(why)")
                            .font(.caption)
                            .foregroundStyle(Brand.muted)
                    }

                    sourceControls

                    if model.isLoadingCandidates {
                        ProgressView().tint(Brand.inkSoft).frame(maxWidth: .infinity).padding()
                    } else if let message = model.candidateMessage, model.candidates.isEmpty {
                        QuietText(message)
                    }

                    ForEach(model.candidates) { track in
                        CandidateCard(track: track, coverURL: settings.coverURL(track.id), isSelected: selected == track) {
                            selected = selected == track ? nil : track
                        }
                    }

                    if !model.candidates.isEmpty {
                        Button {
                            selected = nil
                            Task { await model.shuffle() }
                        } label: {
                            Label(model.source == .search ? "Next five" : "Shuffle again", systemImage: "shuffle")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(Brand.violet)
                        .disabled(model.isLoadingCandidates)
                    }
                }
                .padding(16)
            }
            actionBar
        }
    }

    @ViewBuilder private var sourceControls: some View {
        switch model.source {
        case .showPlaylist:
            Menu {
                if let pinned = model.pinnedPlaylistID {
                    Button("The show's pinned playlist") { choosePlaylist(pinned) }
                }
                ForEach(model.playlists) { p in
                    Button("\(p.name ?? "Untitled") (\(p.songCount ?? 0))") { choosePlaylist(p.id) }
                }
            } label: {
                Label(playlistLabel, systemImage: "music.note.list")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(Brand.pink)
            .task { await model.loadPlaylistsIfNeeded() }
        case .search:
            TextField("Artist, title or album", text: $model.searchText)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { Task { await model.loadCandidates() } }
                .task(id: model.searchText) {
                    // Debounced search as you type.
                    try? await Task.sleep(for: .milliseconds(450))
                    guard !Task.isCancelled, model.searchText.count >= 2 else { return }
                    await model.loadCandidates()
                }
        case .soundsLike, .recent:
            EmptyView()
        }
    }

    private var playlistLabel: String {
        if let chosen = model.chosenPlaylistID, chosen != model.pinnedPlaylistID {
            return model.playlists.first { $0.id == chosen }?.name ?? "Chosen playlist"
        }
        return model.pinnedPlaylistID == nil ? "Choose a playlist" : "Show's pinned playlist"
    }

    private func choosePlaylist(_ id: String?) {
        model.chosenPlaylistID = id
        selected = nil
        Task { await model.loadCandidates() }
    }

    // MARK: Actions

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button {
                pendingPlayNow = false
            } label: {
                Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
            .tint(Brand.violet)

            Button {
                pendingPlayNow = true
            } label: {
                Label("Play now", systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
            .tint(Brand.pink)
        }
        .disabled(selected == nil || working)
        .padding(16)
        .background(.bar)
        .overlay {
            if working { ProgressView().tint(Brand.ink) }
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { pendingPlayNow != nil }, set: { if !$0 { pendingPlayNow = nil } }), titleVisibility: .visible) {
            Button(pendingPlayNow == true ? "Play now" : "Play next") { go() }
        } message: {
            Text(confirmMessage)
        }
    }

    private var confirmTitle: String {
        "\(pendingPlayNow == true ? "Play now" : "Play next"): \(selected?.title ?? "")"
    }

    private var confirmMessage: String {
        let upcoming = model.state?.upcoming ?? []
        var lines: [String] = []
        if upcoming.isEmpty {
            lines.append("Nothing else is queued.")
        } else {
            let names = upcoming.compactMap(\.title).formatted()
            lines.append("This clears the queue (\(names)) so your pick is next.")
            if upcoming.contains(where: { $0.sent == true }) {
                lines.append("Anything already loaded into the mixer may still play first.")
            }
        }
        if pendingPlayNow == true {
            lines.append("Then the current track is skipped.")
        }
        return lines.joined(separator: " ")
    }

    private func go() {
        guard let pick = selected, let playNow = pendingPlayNow else { return }
        pendingPlayNow = nil
        working = true
        Task {
            result = await model.pickNext(pick, playNow: playNow)
            working = false
        }
    }
}

private struct CandidateCard: View {
    var track: LibraryTrack
    var coverURL: URL?
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                CoverArt(url: coverURL, size: 76)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title ?? "Untitled").font(.headline).foregroundStyle(Brand.ink).lineLimit(2)
                    Text(track.artist ?? "Unknown artist").font(.subheadline).foregroundStyle(Brand.inkSoft).lineLimit(1)
                    Text(details).font(.caption).foregroundStyle(Brand.muted).lineLimit(1)
                    if track.isBlocked {
                        Label("Blocked", systemImage: "nosign").font(.caption.weight(.semibold)).foregroundStyle(Brand.bad)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? Brand.pink : Brand.muted)
            }
            .padding(12)
            .background(Brand.indigo, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isSelected ? Brand.pink : Brand.indigoRaised, lineWidth: isSelected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .disabled(track.isBlocked)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var details: String {
        [track.album, track.year.map(String.init), track.duration.map { Durations.clock($0) }, track.energy]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

/// The honest report after the flow (spec §4.2 step 6).
private struct PickNextResultView: View {
    var result: PickNextResult
    var clock: StationClock

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let failure = result.failure {
                    Label("Not queued", systemImage: "xmark.octagon.fill").font(.title2.weight(.bold)).foregroundStyle(Brand.bad)
                    Text(failure).foregroundStyle(Brand.ink)
                    if !result.restored.isEmpty {
                        Text("Put back: \(names(result.restored)).").foregroundStyle(Brand.inkSoft)
                    }
                } else {
                    Label(headline, systemImage: "checkmark.circle.fill").font(.title2.weight(.bold)).foregroundStyle(Brand.good)
                    if let locked = result.lockedIn.first {
                        Text("\(locked.title ?? "A track") is already loaded and will play first; your pick follows it.")
                            .foregroundStyle(Brand.amber)
                    }
                    if !result.cleared.isEmpty {
                        Text("Cleared from the queue: \(names(result.cleared)).").foregroundStyle(Brand.inkSoft)
                    }
                    if let skip = result.skip, skip.autoPlaylistMayFill {
                        Text("The skip found the DJ's pick wasn't ready, so the auto playlist may fill a slot.")
                            .foregroundStyle(Brand.amber)
                    }
                    if let skipFailure = result.skipFailure {
                        Text("The track was queued, but the skip failed: \(skipFailure)").foregroundStyle(Brand.amber)
                    }
                    queueNow
                }
                if !result.restoreFailed.isEmpty {
                    Text("These were removed and couldn't be put back: \(names(result.restoreFailed)). Re-queue them by hand if you want them.")
                        .foregroundStyle(Brand.bad)
                }
            }
            .padding(20)
        }
    }

    private var headline: String {
        if result.pickIsPlaying { return "On air now" }
        if let position = result.pickPosition { return position == 0 ? "Up next" : "Queued at position \(position + 1)" }
        return result.playNow ? "Queued and skipped" : "Queued"
    }

    @ViewBuilder private var queueNow: some View {
        if let state = result.finalState {
            Card(title: "Queue now", systemImage: "list.number") {
                if let current = state.current {
                    row("On air", current)
                }
                ForEach(Array((state.upcoming ?? []).enumerated()), id: \.offset) { index, item in
                    row(index == 0 ? "Next" : "\(index + 1)", item)
                }
            }
        }
    }

    private func row(_ label: String, _ item: QueueItem) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(Brand.muted).frame(width: 48, alignment: .leading)
            VStack(alignment: .leading) {
                Text(item.title ?? "—").font(.subheadline.weight(item.subsonicID == result.pick.id ? .bold : .regular))
                    .foregroundStyle(item.subsonicID == result.pick.id ? Brand.pink : Brand.ink)
                Text(item.artist ?? "").font(.caption).foregroundStyle(Brand.inkSoft)
            }
            Spacer()
            if item.sent == true { Image(systemName: "lock.fill").foregroundStyle(Brand.amber).accessibilityLabel("Loaded") }
        }
    }

    private func names(_ items: [QueueItem]) -> String {
        items.compactMap(\.title).formatted()
    }
}
