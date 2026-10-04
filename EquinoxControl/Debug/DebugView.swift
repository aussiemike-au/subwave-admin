import SwiftUI

struct DebugView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AdminAccess.self) private var access
    @Environment(AppLock.self) private var lock
    @Environment(NetworkMonitor.self) private var network
    @Environment(\.scenePhase) private var scenePhase

    let model: DebugModel
    var openSettings: () -> Void

    @State private var confirming: LadderStep?
    @State private var confirmDoctor = false

    private var debugAllowed: Bool { !network.isExpensive || settings.debugOnCellular }

    private var pollingKey: String? {
        #if DEBUG
        let canLoad = access.canPoll || DebugModel.fixtureDir != nil
        #else
        let canLoad = access.canPoll
        #endif
        guard scenePhase == .active, lock.isUnlocked, canLoad else { return nil }
        return "\(settings.apiBaseURL)|\(debugAllowed)|\(settings.debugPollSeconds)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    AdminBanner(openSettings: openSettings)
                    if model.running != nil || model.outcome != nil {
                        ActionStatusCard(model: model)
                    }
                    HealthCard(model: model) { confirmDoctor = true }
                    LadderCard(model: model) { confirming = $0 }
                        .disabled(!access.canPoll && !fixtureMode)
                    if !debugAllowed {
                        Label("The /debug panels are paused on cellular (about 1.2 MB per refresh). You can allow it in Settings.",
                              systemImage: "antenna.radiowaves.left.and.right.slash")
                            .font(.footnote)
                            .foregroundStyle(Brand.amber)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    DebugPanels(model: model)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .brandScreen()
            .navigationTitle("Debug")
        }
        .task(id: pollingKey) {
            guard pollingKey != nil else { return }
            await model.run(debugAllowed: debugAllowed)
        }
        .sheet(item: $confirming) { step in
            LadderConfirmSheet(step: step) {
                confirming = nil
                Task { await model.perform(step) }
            }
        }
        .confirmationDialog("Run every Doctor check?", isPresented: $confirmDoctor, titleVisibility: .visible) {
            Button("Run Doctor") { Task { await model.runDoctor() } }
        } message: {
            Text("It overwrites the last report, discards the last AI review, and runs a live web search that uses paid API credit. Listeners aren't affected.")
        }
        .sensoryFeedback(trigger: model.outcome?.ok) { _, ok in
            ok.map { $0 ? SensoryFeedback.success : SensoryFeedback.error }
        }
    }

    private var fixtureMode: Bool {
        #if DEBUG
        DebugModel.fixtureDir != nil
        #else
        false
        #endif
    }
}

// MARK: - Tier styling

/// Colour-coded least to most disruptive, always with a label and icon too.
struct TierChip: View {
    var tier: Int

    static func tint(_ tier: Int) -> Color {
        switch tier {
        case 1: Brand.good
        case 2: Brand.warn
        default: Brand.bad
        }
    }

    var body: some View {
        Badge(text: "Tier \(tier)", systemImage: tier >= 3 ? "exclamationmark.octagon" : tier == 2 ? "exclamationmark.triangle" : "checkmark.shield",
              tint: Self.tint(tier))
    }
}

// MARK: - Ladder

private struct LadderCard: View {
    let model: DebugModel
    var choose: (LadderStep) -> Void

    private var steps: [LadderStep] {
        [
            .refreshPlaylist,
            .resetSubsonic,
            .autoPick(on: model.autoPick == false),
            .autoLink(on: model.autoLink == false),
            .restartMixer,
            .stopStream,
            .startStream,
        ]
    }

    var body: some View {
        Card(title: "Restart ladder", systemImage: "stairs") {
            Text("Least to most disruptive. Every step asks first and says what listeners will hear.")
                .font(.caption)
                .foregroundStyle(Brand.muted)
            ForEach(steps) { step in
                row(step).disabled(model.running != nil)
            }
            Divider().overlay(Brand.indigoRaised)
            Text("Container restarts (ops bridge, LAN only)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Brand.muted)
            if !model.bridgeConfigured {
                Label("Set the bridge URL and token in Settings to use these.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(Brand.inkSoft)
            } else if let error = model.bridgeError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(Brand.amber)
            }
            ForEach([LadderStep.restartTTSAdapter, .restartController, .restartBroadcastContainer, .restartStack]) { step in
                row(step)
                    .disabled(!model.bridgeConfigured || model.running != nil)
                    .opacity(model.bridgeConfigured ? 1 : 0.45)
            }
        }
    }

    private func row(_ step: LadderStep) -> some View {
        Button {
            choose(step)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: step.systemImage)
                    .font(.title3)
                    .foregroundStyle(TierChip.tint(step.tier))
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title).font(.headline).foregroundStyle(Brand.ink)
                    Text(step.listenerImpact).font(.caption).foregroundStyle(Brand.inkSoft).lineLimit(2)
                }
                Spacer(minLength: 8)
                TierChip(tier: step.tier)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The step's confirmation. Tier 3 needs Face ID first, then press-and-hold.
private struct LadderConfirmSheet: View {
    let step: LadderStep
    var confirm: () -> Void

    @Environment(AppLock.self) private var lock
    @Environment(\.dismiss) private var dismiss
    @State private var authenticated = false
    @State private var authFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Image(systemName: step.systemImage).font(.largeTitle).foregroundStyle(TierChip.tint(step.tier))
                        Spacer()
                        TierChip(tier: step.tier)
                    }
                    Text(step.title).font(.title2.weight(.bold)).foregroundStyle(Brand.ink)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("What listeners will hear").font(.caption.weight(.semibold)).foregroundStyle(Brand.muted)
                        Text(step.listenerImpact).font(.body).foregroundStyle(Brand.ink)
                    }
                    if let note = step.note {
                        Label(note, systemImage: "info.circle").font(.footnote).foregroundStyle(Brand.inkSoft)
                    }
                    Text(step.route).font(.caption.monospaced()).foregroundStyle(Brand.muted)

                    if step.needsStrongConfirmation && !authenticated {
                        Button {
                            Task {
                                authenticated = await lock.confirm("Confirm \(step.title.lowercased())")
                                authFailed = !authenticated
                            }
                        } label: {
                            Label("Confirm with Face ID", systemImage: "faceid")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 52)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Brand.violet)
                        if authFailed {
                            Text("Not confirmed. Nothing was sent.").font(.footnote).foregroundStyle(Brand.amber)
                        }
                    } else if step.needsStrongConfirmation {
                        HoldToConfirmButton(title: "Hold to \(step.title.lowercased())", tint: TierChip.tint(step.tier), action: confirm)
                    } else {
                        Button(action: confirm) {
                            Text(step.title)
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 52)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(TierChip.tint(step.tier))
                    }
                }
                .padding(20)
            }
            .brandScreen()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Fires only after a continuous 1.5 s press. VoiceOver users get a named action instead.
struct HoldToConfirmButton: View {
    var title: String
    var tint: Color
    var action: () -> Void

    @State private var progress: CGFloat = 0
    @State private var done = false

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tint.opacity(0.2))
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(tint)
                    .frame(width: geo.size.width * progress)
            }
            Text(title)
                .font(.headline)
                .foregroundStyle(Brand.ink)
                .frame(maxWidth: .infinity)
        }
        .frame(height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onLongPressGesture(minimumDuration: 1.5, maximumDistance: 40) {
            guard !done else { return }
            done = true
            action()
        } onPressingChanged: { pressing in
            withAnimation(pressing ? .linear(duration: 1.5) : .easeOut(duration: 0.2)) {
                progress = pressing ? 1 : 0
            }
        }
        .sensoryFeedback(.impact(weight: .heavy), trigger: done)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityHint("Press and hold for a second and a half")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text(title)) {
            guard !done else { return }
            done = true
            action()
        }
    }
}

// MARK: - Result and recovery

private struct ActionStatusCard: View {
    let model: DebugModel

    var body: some View {
        Card(title: "Last action", systemImage: "waveform.path.ecg") {
            if let running = model.running, model.outcome == nil {
                HStack(spacing: 8) {
                    ProgressView().tint(Brand.inkSoft)
                    Text("\(running.title)…").foregroundStyle(Brand.ink)
                }
            }
            if let outcome = model.outcome {
                Label(outcome.detail, systemImage: outcome.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(outcome.ok ? Brand.good : Brand.bad)
            }
            if let snap = model.recovery {
                VStack(alignment: .leading, spacing: 4) {
                    row("Controller", controllerText(snap.controller), controllerTint(snap.controller))
                    row("Stream", snap.streamOnline.map { $0 ? "Online" : "Offline" } ?? "Unknown",
                        snap.streamOnline == true ? Brand.good : Brand.amber)
                    if let title = snap.title { row("Now playing", title, Brand.inkSoft) }
                    HStack(spacing: 6) {
                        if model.isWatching { ProgressView().controlSize(.small).tint(Brand.inkSoft) }
                        Text(model.isWatching ? "Watching… (as of \(model.clock.time(snap.at)))" : "Checked \(model.clock.time(snap.at))")
                            .font(.caption)
                            .foregroundStyle(Brand.muted)
                    }
                }
            }
        }
    }

    private func row(_ label: String, _ value: String, _ tint: Color) -> some View {
        HStack {
            Text(label).font(.footnote).foregroundStyle(Brand.muted)
            Spacer()
            Text(value).font(.footnote.weight(.semibold)).foregroundStyle(tint)
        }
    }

    private func controllerText(_ c: RecoverySnapshot.Controller) -> String {
        switch c {
        case .onAir: "On air"
        case .starting: "Coming back…"
        case .unreachable(let why): "Unreachable: \(why)"
        }
    }

    private func controllerTint(_ c: RecoverySnapshot.Controller) -> Color {
        switch c {
        case .onAir: Brand.good
        case .starting: Brand.amber
        case .unreachable: Brand.bad
        }
    }
}
