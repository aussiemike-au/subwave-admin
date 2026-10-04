import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AdminAccess.self) private var access
    let client: SubWaveClient
    let bridge: OpsBridgeClient

    @State private var username = ""
    @State private var password = ""
    @State private var bridgeToken = ""
    @State private var hasBridgeToken = Keychain.read(.bridgeToken) != nil
    @State private var tokenSummary = OpsBridgeClient.savedTokenSummary()
    @State private var isWorking = false
    @State private var adminResult: Result?
    @State private var testResults: [Result] = []
    @State private var bridgeResults: [Result] = []
    @State private var keychainError: String?

    struct Result: Identifiable {
        let id = UUID()
        var ok: Bool
        var text: String
    }

    var body: some View {
        @Bindable var settings = settings

        NavigationStack {
            Form {
                Section {
                    Picker("Connect via", selection: $settings.endpoint) {
                        ForEach(AppSettings.Endpoint.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    urlField("Public URL", text: $settings.publicURL)
                    urlField("LAN URL", text: $settings.lanURL)
                    Button {
                        Task { await testConnection() }
                    } label: {
                        Label("Test connection", systemImage: "bolt.horizontal.circle")
                    }
                    .disabled(isWorking)
                    ForEach(testResults) { resultRow($0) }
                } header: {
                    Text("Station")
                } footer: {
                    Text("Admin lockouts are per client IP: on LAN the phone has its own; on the public URL it's per client only since the CF-Connecting-IP fix.")
                }

                Section {
                    adminStatusRow
                    TextField("Username", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(access.credentialState == .none ? "Password" : "New password", text: $password)
                        .textContentType(.password)
                    Button {
                        Task { await saveAndVerify() }
                    } label: {
                        Label("Save and verify", systemImage: "checkmark.shield")
                    }
                    .disabled(isWorking || username.isEmpty || password.isEmpty || access.isLockedOut)
                    if access.credentialState == .unverified {
                        Button {
                            Task { await verifyStored() }
                        } label: {
                            Label("Verify saved credentials", systemImage: "checkmark.shield")
                        }
                        .disabled(isWorking || access.isLockedOut)
                    }
                    if let adminResult { resultRow(adminResult) }
                    if access.credentialState != .none {
                        Button("Remove credentials", role: .destructive) {
                            do {
                                try access.clear()
                                username = ""
                                adminResult = nil
                            } catch {
                                keychainError = "Couldn't remove them from the Keychain."
                            }
                        }
                    }
                } header: {
                    Text("Admin login")
                } footer: {
                    Text("Checked once with GET /settings. Ten wrong attempts lock admin access out for 15 minutes, so the app never retries a rejected password on its own.")
                }

                Section {
                    urlField("Bridge URL", text: $settings.bridgeURL, prompt: "http://192.168.2.11:7720")
                    if let tokenSummary {
                        LabeledContent("Saved token", value: tokenSummary)
                            .font(.footnote.monospaced())
                    }
                    SecureField(hasBridgeToken ? "Token saved (enter to replace)" : "Bearer token", text: $bridgeToken)
                    Button("Save token") { saveBridgeToken(bridgeToken) }
                        .disabled(bridgeToken.isEmpty)
                    Button {
                        saveBridgeToken(UIPasteboard.general.string ?? "")
                    } label: {
                        Label("Paste token from clipboard", systemImage: "doc.on.clipboard")
                    }
                    if hasBridgeToken {
                        Button("Remove token", role: .destructive) {
                            try? Keychain.write(nil, for: .bridgeToken)
                            hasBridgeToken = false
                            tokenSummary = nil
                        }
                    }
                    Button {
                        Task { await testBridge() }
                    } label: {
                        Label("Test bridge", systemImage: "bolt.horizontal.circle")
                    }
                    .disabled(isWorking || settings.bridgeURL.isEmpty)
                    ForEach(bridgeResults) { resultRow($0) }
                } header: {
                    Text("Ops bridge")
                } footer: {
                    Text("LAN only (home Wi-Fi or VPN). Container restarts (Tiers 4–5), container state, RunPod health and listener countries. Ten wrong tokens lock this phone out of the bridge for 15 minutes.")
                }

                Section {
                    interval("Now playing and queue", $settings.livePollSeconds, 3...60)
                    interval("Booth feed", $settings.sessionPollSeconds, 5...120)
                    interval("Connections", $settings.connectionsPollSeconds, 10...300)
                    interval("Requests and likes", $settings.interactionsPollSeconds, 15...600)
                    interval("Why-panel (/debug)", $settings.debugPollSeconds, AppSettings.minimumDebugPollSeconds...120)
                    Toggle("Allow /debug on cellular", isOn: $settings.debugOnCellular)
                } header: {
                    Text("Polling")
                } footer: {
                    Text("Polling runs only while the Live tab is open and the app is in the foreground. /debug is about 1.2 MB per call.")
                }

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                    LabeledContent("Built against", value: "SUB/WAVE v1.16.0")
                }
            }
            .brandScreen()
            .navigationTitle("Settings")
            .onAppear { if username.isEmpty { username = access.username } }
            .alert("Keychain error", isPresented: .constant(keychainError != nil)) {
                Button("OK") { keychainError = nil }
            } message: {
                Text(keychainError ?? "")
            }
        }
    }

    // MARK: Rows

    @ViewBuilder private var adminStatusRow: some View {
        if access.isLockedOut, let until = access.lockoutUntil {
            Label {
                Text("Locked out. Nothing is sent for \(Text(timerInterval: Date.now...until, countsDown: true)).")
            } icon: {
                Image(systemName: "lock.trianglebadge.exclamationmark").foregroundStyle(Brand.bad)
            }
        } else {
            switch access.credentialState {
            case .none: Label("Not set", systemImage: "key").foregroundStyle(Brand.muted)
            case .unverified: Label("Saved, not verified", systemImage: "questionmark.circle").foregroundStyle(Brand.amber)
            case .verified: Label("Verified as \(access.username)", systemImage: "checkmark.seal.fill").foregroundStyle(Brand.good)
            case .rejected: Label("Rejected by the server. Re-enter the password.", systemImage: "xmark.octagon").foregroundStyle(Brand.bad)
            }
        }
    }

    private func resultRow(_ result: Result) -> some View {
        Label(result.text, systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(result.ok ? Brand.good : Brand.amber)
    }

    private func urlField(_ title: String, text: Binding<String>, prompt: String? = nil) -> some View {
        LabeledContent(title) {
            TextField(title, text: text, prompt: prompt.map { Text($0) })
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
        }
    }

    private func interval(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        Stepper(value: value, in: range, step: value.wrappedValue < 30 ? 1 : 5) {
            LabeledContent(title, value: "\(Int(value.wrappedValue)) s")
        }
    }

    // MARK: Actions

    private func saveAndVerify() async {
        do {
            try access.store(AdminCredentials(username: username, password: password))
        } catch {
            keychainError = "Couldn't save the credentials to the Keychain."
            return
        }
        password = ""
        await verifyStored()
    }

    private func verifyStored() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await client.validateCredentials()
            adminResult = Result(ok: true, text: "Signed in.")
        } catch let error as SubWaveError {
            adminResult = Result(ok: false, text: error.message)
        } catch {
            adminResult = Result(ok: false, text: error.localizedDescription)
        }
    }

    private func testConnection() async {
        isWorking = true
        defer { isWorking = false }
        var results: [Result] = []

        let started = Date.now
        do {
            let health = try await client.health()
            let ms = Int(Date.now.timeIntervalSince(started) * 1000)
            results.append(Result(ok: true, text: "\(settings.endpoint.label): \(health.status ?? "ok") in \(ms) ms"))
        } catch let error as SubWaveError {
            results.append(Result(ok: false, text: "\(settings.endpoint.label): \(error.message)"))
        } catch {
            results.append(Result(ok: false, text: error.localizedDescription))
        }

        // One admin check, and only when the gate would allow it anyway.
        if access.credentialState == .verified || access.credentialState == .unverified, !access.isLockedOut {
            do {
                try await client.validateCredentials()
                results.append(Result(ok: true, text: "Admin login accepted."))
            } catch let error as SubWaveError {
                results.append(Result(ok: false, text: error.message))
            } catch {
                results.append(Result(ok: false, text: error.localizedDescription))
            }
        }
        testResults = results
    }

    private func testBridge() async {
        isWorking = true
        defer { isWorking = false }
        var results: [Result] = []
        do {
            try await bridge.ping()
            results.append(Result(ok: true, text: "Bridge reachable."))
            if hasBridgeToken {
                let r = try await bridge.containers()
                let running = (r.containers ?? []).filter { $0.running == true }.count
                results.append(Result(ok: true, text: "Token accepted. \(running) of \(r.containers?.count ?? 0) containers running; station \(r.station ?? "unknown")."))
            } else {
                results.append(Result(ok: false, text: "Save a token to use it."))
            }
        } catch let error as BridgeError {
            results.append(Result(ok: false, text: error.message))
        } catch {
            results.append(Result(ok: false, text: error.localizedDescription))
        }
        bridgeResults = results
    }

    private func saveBridgeToken(_ raw: String) {
        guard let token = OpsBridgeClient.normalizeToken(raw) else {
            bridgeResults = [Result(ok: false, text: raw.isEmpty ? "The clipboard is empty." : "That isn't a token: it contains spaces or line breaks in the middle.")]
            return
        }
        do {
            try Keychain.write(Data(token.utf8), for: .bridgeToken)
            bridgeToken = ""
            hasBridgeToken = true
            tokenSummary = OpsBridgeClient.savedTokenSummary()
            bridgeResults = [Result(ok: true, text: "Token saved. Tap Test bridge to check it.")]
        } catch {
            keychainError = "Couldn't save the token to the Keychain."
        }
    }
}
