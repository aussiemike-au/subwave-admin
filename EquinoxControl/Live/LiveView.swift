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
            ScrollView {
                LazyVStack(spacing: 16) {
                    AdminBanner(openSettings: openSettings)
                    StatusStrip(model: model)
                    ShowCard(model: model)
                    NowPlayingCard(model: model)
                    WhyPanel(model: model)
                    QueueCard(model: model)
                    BoothFeedCard(model: model)
                    ListenersCard(model: model)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable { await model.refreshAll() }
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
    var openSettings: () -> Void

    var body: some View {
        if access.isLockedOut, let until = access.lockoutUntil {
            banner(
                icon: "lock.trianglebadge.exclamationmark",
                tint: Brand.bad,
                title: "Admin access locked out",
                detail: Text("Too many failed sign-ins. Nothing will be sent until it clears in \(Text(timerInterval: Date.now...until, countsDown: true)).")
            )
        } else {
            switch access.credentialState {
            case .none:
                banner(icon: "key", tint: Brand.violet, title: "Add admin credentials",
                       detail: Text("Listeners, requests, likes and slot timing need the admin login."))
            case .unverified:
                banner(icon: "key", tint: Brand.amber, title: "Verify admin credentials",
                       detail: Text("They're saved but haven't been checked yet. Admin panels stay off until they are."))
            case .rejected:
                banner(icon: "exclamationmark.triangle", tint: Brand.bad, title: "Admin password rejected",
                       detail: Text("Admin polling has stopped. Re-enter the credentials in Settings."))
            case .verified:
                EmptyView()
            }
        }
    }

    private func banner(icon: String, tint: Color, title: String, detail: Text) -> some View {
        Button(action: openSettings) {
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
        .accessibilityHint("Opens Settings")
    }
}
