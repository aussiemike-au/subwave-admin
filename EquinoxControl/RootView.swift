import SwiftUI

struct RootView: View {
    enum Tab: Hashable {
        case live, producer, stats, debug, settings
    }

    let services: AppServices
    @Environment(AppLock.self) private var lock
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: Tab = {
        #if DEBUG
        // `-startTab stats` etc., for simulator checks.
        switch UserDefaults.standard.string(forKey: "startTab") {
        case "producer": return .producer
        case "stats": return .stats
        case "debug": return .debug
        case "settings": return .settings
        default: return .live
        }
        #else
        return .live
        #endif
    }()

    var body: some View {
        TabView(selection: $tab) {
            LiveView(model: services.live) { tab = .settings }
                .monitorBar()
                .tabItem { Label("Live", systemImage: "dot.radiowaves.left.and.right") }
                .tag(Tab.live)
            ProducerView(model: services.producer, jingles: services.jingles) { tab = .settings }
                .monitorBar()
                .tabItem { Label("Producer", systemImage: "slider.horizontal.3") }
                .tag(Tab.producer)
            StatsView(model: services.stats) { tab = .settings }
                .monitorBar()
                .tabItem { Label("Stats", systemImage: "chart.xyaxis.line") }
                .tag(Tab.stats)
            DebugView(model: services.debug) { tab = .settings }
                .monitorBar()
                .tabItem { Label("Debug", systemImage: "stethoscope") }
                .tag(Tab.debug)
            SettingsView(client: services.client, bridge: services.bridge)
                .monitorBar()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .overlay {
            if !lock.isUnlocked {
                LockScreen()
            } else if scenePhase != .active {
                // Keeps station details out of the app switcher snapshot.
                PrivacyCover()
            }
        }
        // Setup sits behind the lock like everything else.
        .fullScreenCover(isPresented: Binding(
            get: { services.setup.isPresented && lock.isUnlocked },
            set: { if !$0 { services.setup.isPresented = false } }
        ), onDismiss: { tab = .live }) {
            SetupView(client: services.client)
                .environment(services.settings)
                .environment(services.access)
                .environment(services.setup)
                .interactiveDismissDisabled()
        }
        .onChange(of: scenePhase) { _, phase in
            lock.scenePhaseChanged(to: phase)
            if phase == .active, !lock.isUnlocked {
                Task { await lock.unlock() }
            }
        }
        .task {
            #if DEBUG
            // For simulator checks of the Monitor, where nothing can tap Play.
            if ProcessInfo.processInfo.arguments.contains("-autoplayMonitor") { services.monitor.play() }
            // `-pairCode 123456`: pair a simulator without typing (screenshots, checks).
            if let code = UserDefaults.standard.string(forKey: "pairCode"), services.access.paired == nil {
                _ = try? await services.client.pair(code: code, name: "Simulator")
            }
            #endif
            await lock.unlock()
        }
    }
}

private struct LockScreen: View {
    @Environment(AppLock.self) private var lock

    var body: some View {
        ZStack {
            Brand.background.ignoresSafeArea()
            VStack(spacing: 24) {
                Spacer()
                ZStack {
                    Circle().strokeBorder(Brand.ring, lineWidth: 14)
                    Image(systemName: "faceid").font(.system(size: 44)).foregroundStyle(Brand.ink)
                }
                .frame(width: 140, height: 140)
                .accessibilityHidden(true)

                Text("SubWave Admin")
                    .font(.title.weight(.heavy))
                    .foregroundStyle(Brand.ink)

                if let problem = lock.problem {
                    Text(problem)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Brand.amber)
                        .padding(.horizontal, 32)
                }
                Spacer()
                Button {
                    Task { await lock.unlock() }
                } label: {
                    Label("Unlock", systemImage: "faceid")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.violet)
                .disabled(lock.isAuthenticating)
                .padding(.horizontal, 32)

                #if DEBUG
                if lock.canBypass {
                    Button("Continue without Face ID (debug build)") { lock.bypassForDevelopment() }
                        .font(.footnote)
                        .tint(Brand.inkSoft)
                }
                #endif
            }
            .padding(.bottom, 32)
        }
    }
}

private struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Brand.background.ignoresSafeArea()
            Circle().strokeBorder(Brand.ring, lineWidth: 14).frame(width: 120, height: 120)
        }
        .accessibilityHidden(true)
    }
}
