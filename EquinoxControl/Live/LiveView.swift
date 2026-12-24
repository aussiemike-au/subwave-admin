import SwiftUI

struct LiveView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AdminAccess.self) private var access
    @Environment(AppLock.self) private var lock
    @Environment(\.scenePhase) private var scenePhase

    let model: LiveModel
    var openSettings: () -> Void

    /// Polling restarts whenever this changes, and stops while it's nil.
    private var pollingKey: String? {
        guard scenePhase == .active, lock.isUnlocked else { return nil }
        return "\(settings.apiBaseURL)|\(access.canPoll)"
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    AdminBanner(openSettings: openSettings)
                    StatusStrip(model: model)
                    ShowCard(model: model)
                    NowPlayingCard(model: model)
                    SeamsCard(model: model).id("seams")
                    WhyPanel(model: model)
                    QueueCard(model: model).id("queue")
                    BoothFeedCard(model: model)
                    ListenersCard(model: model)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable { await model.refreshAll() }
            #if DEBUG
            // `-liveScrollTo seams` etc., for simulator screenshots.
            .task {
                guard let target = UserDefaults.standard.string(forKey: "liveScrollTo") else { return }
                try? await Task.sleep(for: .seconds(4))
                proxy.scrollTo(target, anchor: .top)
            }
            #endif
            }
            .brandScreen()
            .navigationTitle("Live")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    EndpointChip()
                }
            }
        }
        .task(id: pollingKey) {
            guard pollingKey != nil else { return }
            await model.run()
        }
    }
}

/// Shows which endpoint the app is talking to.
private struct EndpointChip: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Badge(
            text: settings.endpoint.label,
            systemImage: settings.endpoint == .lan ? "house" : "globe",
            tint: settings.endpoint == .lan ? Brand.amber : Brand.violet
        )
        .accessibilityLabel("Connected via \(settings.endpoint.label) URL")
    }
}

/// Explains why admin panels are empty, and never offers an automatic retry.
struct AdminBanner: View {
    @Environment(AdminAccess.self) private var access
    @Environment(SetupFlow.self) private var setup
    @Environment(AppSettings.self) private var settings
    var openSettings: () -> Void

    var body: some View {
        if !settings.isStationConfigured {
            banner(icon: "dot.radiowaves.left.and.right", tint: Brand.violet, title: "Add your station",
                   detail: Text("Tell the app where your SUB/WAVE station is, then pair this phone."),
                   hint: "Opens setup") { setup.open(at: .station) }
        } else if access.isLockedOut, let until = access.lockoutUntil {
            banner(
                icon: "lock.trianglebadge.exclamationmark",
                tint: Brand.bad,
                title: "Admin access locked out",
                detail: Text("Too many failed sign-ins. Nothing will be sent until it clears in \(Text(timerInterval: Date.now...until, countsDown: true)).")
            )
        } else {
            switch access.credentialState {
            case .none:
                banner(icon: "iphone.radiowaves.left.and.right", tint: Brand.violet, title: "Pair this phone",
                       detail: Text("Seams, jingles, countries and slot timing need this phone paired with the station. Takes a minute."),
                       hint: "Opens pairing") { setup.open(at: .pair) }
            case .unverified:
                banner(icon: "key", tint: Brand.amber, title: "Verify sign-in",
                       detail: Text("It's saved but hasn't been checked yet. Station panels stay off until it is."))
            case .rejected where access.usesToken:
                banner(icon: "exclamationmark.triangle", tint: Brand.bad, title: "Phone unpaired by the station",
                       detail: Text("Its key was refused, probably removed in the web admin. Tap to pair again."),
                       hint: "Opens pairing") { setup.open(at: .pair) }
            case .rejected:
                banner(icon: "exclamationmark.triangle", tint: Brand.bad, title: "Admin password rejected",
                       detail: Text("Admin polling has stopped. Re-enter the credentials in Settings, or pair this phone instead."))
            case .verified:
                EmptyView()
            }
        }
    }

    private func banner(icon: String, tint: Color, title: String, detail: Text,
                        hint: String = "Opens Settings", action: (() -> Void)? = nil) -> some View {
        Button(action: action ?? openSettings) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).font(.title3).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(Brand.ink)
                    detail.font(.subheadline).foregroundStyle(Brand.inkSoft)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Brand.muted)
            }
            .padding(14)
            .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(tint.opacity(0.6)))
        }
        .buttonStyle(.plain)
        .accessibilityHint(hint)
    }
}
