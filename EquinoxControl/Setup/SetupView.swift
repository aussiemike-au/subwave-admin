import SwiftUI
import UIKit

/// First-launch setup: welcome → station address → pair this phone → done.
struct SetupView: View {
    @Environment(SetupFlow.self) private var flow
    @Environment(AppSettings.self) private var settings
    let client: SubWaveClient

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                Group {
                    switch flow.step {
                    case .welcome: WelcomeStep()
                    case .station: StationStep(client: client)
                    case .pair: PairStep(client: client)
                    case .done: DoneStep()
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Brand.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.25), value: flow.step)
    }

    private var header: some View {
        HStack {
            Button {
                flow.step = SetupFlow.Step(rawValue: flow.step.rawValue - 1) ?? .welcome
            } label: {
                Label("Back", systemImage: "chevron.left")
            }
            .opacity(flow.step == .welcome || flow.step == .done ? 0 : 1)
            .disabled(flow.step == .welcome || flow.step == .done)
            Spacer()
            ProgressDots(step: flow.step)
            Spacer()
            Button("Later") {
                settings.onboarded = true
                flow.isPresented = false
            }
            .opacity(settings.isStationConfigured && flow.step != .done ? 1 : 0)
            .disabled(!settings.isStationConfigured || flow.step == .done)
        }
        .font(.subheadline)
        .tint(Brand.inkSoft)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .frame(minHeight: 44)
    }
}

private struct ProgressDots: View {
    let step: SetupFlow.Step

    var body: some View {
        HStack(spacing: 8) {
            ForEach(SetupFlow.Step.allCases, id: \.self) { s in
                Capsule()
                    .fill(s.rawValue <= step.rawValue ? Brand.pink : Brand.indigoRaised)
                    .frame(width: s == step ? 22 : 8, height: 8)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(step.rawValue + 1) of \(SetupFlow.Step.allCases.count)")
    }
}

// MARK: - Shared pieces

private struct StepTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.largeTitle.weight(.heavy)).foregroundStyle(Brand.ink)
            Text(subtitle).font(.body).foregroundStyle(Brand.inkSoft).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PrimaryButton: View {
    let title: String
    var systemImage: String?
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(.white) }
                Text(title).font(.headline)
                if let systemImage, !busy { Image(systemName: systemImage) }
            }
            .frame(maxWidth: .infinity, minHeight: 54)
        }
        .buttonStyle(.borderedProminent)
        .tint(Brand.pink)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct ResultLine: View {
    let ok: Bool
    let text: String

    var body: some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(ok ? Brand.good : Brand.amber)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - 1. Welcome

private struct WelcomeStep: View {
    @Environment(SetupFlow.self) private var flow

    var body: some View {
        VStack(spacing: 28) {
            ZStack {
                Circle().strokeBorder(Brand.ring, lineWidth: 16)
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 52, weight: .bold))
                    .foregroundStyle(Brand.ink)
            }
            .frame(width: 150, height: 150)
            .padding(.top, 24)
            .accessibilityHidden(true)

            StepTitle(title: "Run your station from your phone",
                      subtitle: "Watch what's on air, shape the mixes, fire jingles and keep an eye on listeners, for any SUB/WAVE station you run.")

            VStack(alignment: .leading, spacing: 14) {
                bullet("1.circle.fill", "Tell the app where your station is")
                bullet("2.circle.fill", "Pair this phone with a 6-digit code from your web admin")
                bullet("3.circle.fill", "That's it: no password is stored on the phone")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            PrimaryButton(title: "Get started", systemImage: "arrow.right") { flow.step = .station }
        }
    }

    private func bullet(_ icon: String, _ text: String) -> some View {
        Label {
            Text(text).foregroundStyle(Brand.ink)
        } icon: {
            Image(systemName: icon).foregroundStyle(Brand.pink)
        }
        .font(.body)
    }
}

// MARK: - 2. Station

private struct StationStep: View {
    @Environment(SetupFlow.self) private var flow
    @Environment(AppSettings.self) private var settings
    let client: SubWaveClient

    @State private var address = ""
    @State private var checking = false
    @State private var probe: StationProbe?
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            StepTitle(title: "Your station",
                      subtitle: "The address you open your SUB/WAVE player or web admin on.")

            VStack(alignment: .leading, spacing: 8) {
                TextField("myradio.app", text: $address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($focused)
                    .onSubmit { Task { await check() } }
                    .font(.title3)
                    .padding(14)
                    .background(Brand.indigo, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Brand.indigoRaised))
                Text(verbatim: "Only on your home Wi-Fi? Use its local address instead, e.g. http://192.168.1.20:7700. You can add both later in Settings.")
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
            }

            if let probe {
                VStack(alignment: .leading, spacing: 10) {
                    ResultLine(ok: true, text: "Found \(probe.name ?? "your station")\(probe.status == "on-air" ? " · on air" : "")")
                    switch probe.pairing {
                    case true?:
                        ResultLine(ok: true, text: "Supports pairing this app")
                    case false?:
                        ResultLine(ok: false, text: "This station runs an older SUB/WAVE without app pairing. Update it to 1.38 or later, or sign in with the admin password in Settings → Advanced.")
                    case nil:
                        ResultLine(ok: false, text: "Couldn't tell whether this station supports pairing. You can still try.")
                    }
                }
                .padding(14)
                .background(Brand.indigo, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if let problem {
                ResultLine(ok: false, text: problem)
            }

            if probe == nil {
                PrimaryButton(title: "Check station", systemImage: "antenna.radiowaves.left.and.right", busy: checking) {
                    Task { await check() }
                }
                .disabled(checking || address.trimmingCharacters(in: .whitespaces).isEmpty)
            } else if probe?.pairing == false {
                PrimaryButton(title: "Finish", systemImage: "checkmark") {
                    settings.onboarded = true
                    flow.isPresented = false
                }
            } else {
                PrimaryButton(title: "Continue", systemImage: "arrow.right") { flow.step = .pair }
            }
        }
        .onAppear {
            if address.isEmpty, settings.isStationConfigured, settings.endpoint == .publicInternet {
                address = settings.publicURL.replacingOccurrences(of: "/api", with: "")
            } else if address.isEmpty {
                focused = true
            }
        }
        .onChange(of: address) { _, _ in
            probe = nil
            problem = nil
        }
    }

    private func check() async {
        focused = false
        guard let api = AppSettings.apiURL(fromStationAddress: address) else {
            problem = "That doesn't look like a web address. Try something like myradio.app."
            return
        }
        checking = true
        defer { checking = false }
        problem = nil
        let previous = (settings.publicURL, settings.endpoint)
        settings.publicURL = api
        settings.endpoint = .publicInternet
        do {
            probe = try await client.probeStation()
        } catch let error as SubWaveError {
            (settings.publicURL, settings.endpoint) = previous
            problem = error == .starting
                ? "The station is restarting. Try again in a moment."
                : "Couldn't reach a SUB/WAVE station there (\(error.message)). Check the address, and that this phone can reach it."
        } catch {
            (settings.publicURL, settings.endpoint) = previous
            problem = "Couldn't reach a SUB/WAVE station there. Check the address, and that this phone can reach it."
        }
    }
}

// MARK: - 3. Pair

private struct PairStep: View {
    @Environment(SetupFlow.self) private var flow
    @Environment(AdminAccess.self) private var access
    let client: SubWaveClient

    @State private var code = ""
    @State private var deviceName = UIDevice.current.name
    @State private var pairing = false
    @State private var problem: String?
    @FocusState private var codeFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            StepTitle(title: "Pair this phone",
                      subtitle: "Make a one-time code in your station's web admin, then type it here. The phone gets its own key, so no password is stored on it.")

            if access.usesToken, access.credentialState == .verified, let paired = access.paired {
                ResultLine(ok: true, text: "Already paired as \(paired.name ?? "this phone") (\(paired.scopeList)).")
                PrimaryButton(title: "Continue", systemImage: "arrow.right") { flow.step = .done }
            } else {
                PairingDiagram()

                VStack(alignment: .leading, spacing: 10) {
                    Text("PAIRING CODE").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Brand.muted)
                    CodeField(code: $code, focused: $codeFocused)
                    HStack {
                        Text("This phone's name").font(.subheadline).foregroundStyle(Brand.inkSoft)
                        Spacer()
                        TextField("Device name", text: $deviceName)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(Brand.ink)
                    }
                    .padding(.top, 4)
                    Text("Shown in the web admin's Paired devices list.")
                        .font(.caption).foregroundStyle(Brand.muted)
                }

                if let problem { ResultLine(ok: false, text: problem) }

                PrimaryButton(title: "Pair", systemImage: "iphone.radiowaves.left.and.right", busy: pairing) {
                    Task { await pair() }
                }
                .disabled(pairing || code.count != 6 || deviceName.trimmingCharacters(in: .whitespaces).isEmpty)

                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        scope("read", "See what's on air, the queue, seams, listener countries and stats.")
                        scope("air", "Shape mixes, skip, pick next and play jingles.")
                        scope("shows", "Start and end takeovers.")
                        scope("stream", "Restart the mixer and start or stop the stream.")
                        Text("Leave admin unticked: it would let the phone change every station setting and see listener addresses.")
                            .font(.caption).foregroundStyle(Brand.muted)
                    }
                    .padding(.top, 8)
                } label: {
                    Text("Why these four permissions?").font(.subheadline).foregroundStyle(Brand.inkSoft)
                }
                .tint(Brand.inkSoft)

                Button("Skip pairing for now") { flow.step = .done }
                    .font(.subheadline)
                    .tint(Brand.muted)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func scope(_ name: String, _ what: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name).font(.subheadline.monospaced().weight(.semibold)).foregroundStyle(Brand.pink).frame(width: 56, alignment: .leading)
            Text(what).font(.subheadline).foregroundStyle(Brand.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pair() async {
        codeFocused = false
        pairing = true
        defer { pairing = false }
        problem = nil
        do {
            _ = try await client.pair(code: code, name: deviceName.trimmingCharacters(in: .whitespaces))
            code = ""
            flow.step = .done
        } catch let error as SubWaveError {
            problem = error.message
        } catch is Keychain.Failure {
            problem = "Paired, but couldn't save the key on this phone. Remove the device in the web admin and try again."
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Six boxes over one hidden text field, so the system can fill a code too.
private struct CodeField: View {
    @Binding var code: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        ZStack {
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused(focused)
                .foregroundStyle(.clear)
                .tint(.clear)
                .onChange(of: code) { _, new in
                    let digits = String(new.filter(\.isNumber).prefix(6))
                    if digits != new { code = digits }
                }
                .accessibilityLabel("Pairing code")
            HStack(spacing: 8) {
                ForEach(0..<6, id: \.self) { i in
                    box(i)
                    if i == 2 { Text("·").foregroundStyle(Brand.muted) }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onTapGesture { focused.wrappedValue = true }
    }

    private func box(_ i: Int) -> some View {
        let chars = Array(code)
        let active = focused.wrappedValue && i == min(chars.count, 5)
        return Text(i < chars.count ? String(chars[i]) : "")
            .font(.system(size: 28, weight: .bold, design: .monospaced))
            .foregroundStyle(Brand.ink)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(Brand.indigo, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(active ? Brand.pink : Brand.indigoRaised, lineWidth: active ? 2 : 1))
    }
}

// MARK: - The mini diagram

/// Where to make a pairing code, drawn rather than screenshotted so it stays
/// sharp and is easy to change if the web admin moves things.
private struct PairingDiagram: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("IN YOUR WEB ADMIN").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Brand.muted)
            step(1, Text("Open **System → Connect** in the sidebar.")) { MiniSidebar() }
            step(2, Text("Under **Access → Pair a device**, tick **read, air, shows** and **stream**, then **Make a pairing code**. It asks for your admin password once.")) { MiniPairBox() }
            step(3, Text("Type the 6 digits below. The code lasts **5 minutes**.")) { MiniCode() }
        }
        .padding(16)
        .background(Brand.indigo.opacity(0.7), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Brand.indigoRaised))
    }

    private func step<Art: View>(_ n: Int, _ text: Text, @ViewBuilder art: () -> Art) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)")
                .font(.subheadline.weight(.heavy))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Brand.pink, in: Circle())
            VStack(alignment: .leading, spacing: 8) {
                text.font(.subheadline).foregroundStyle(Brand.ink).fixedSize(horizontal: false, vertical: true)
                art().accessibilityHidden(true)
            }
        }
    }
}

/// A stand-in for the web admin's dark panels.
private struct MiniPanel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .padding(10)
            .frame(maxWidth: 230, alignment: .leading)
            .background(Color(hex: 0x1F1D1C), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
    }
}

private struct MiniSidebar: View {
    var body: some View {
        MiniPanel {
            caption("MONITOR")
            row("dot.radiowaves.left.and.right", "DASH")
            row("chart.bar", "STATS")
            caption("SYSTEM").padding(.top, 4)
            row("powerplug", "CONNECT", highlighted: true)
            row("music.note", "MUSIC SOURCE")
            row("slider.horizontal.3", "SETTINGS")
        }
    }

    private func caption(_ s: String) -> some View {
        Text(s).font(.system(size: 8, weight: .semibold)).tracking(1.2).foregroundStyle(Color.white.opacity(0.45))
    }

    private func row(_ icon: String, _ s: String, highlighted: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 9))
            Text(s).font(.system(size: 10, weight: .semibold)).tracking(1)
            Spacer(minLength: 0)
            if highlighted { Image(systemName: "hand.point.left.fill").font(.system(size: 11)).foregroundStyle(.white) }
        }
        .foregroundStyle(highlighted ? Color.white : Color.white.opacity(0.7))
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(highlighted ? Color(hex: 0xE0484E) : .clear, in: RoundedRectangle(cornerRadius: 3))
    }
}

private struct MiniPairBox: View {
    var body: some View {
        MiniPanel {
            Text("PAIR A DEVICE").font(.system(size: 9, weight: .bold)).tracking(1.2).foregroundStyle(.white)
            ForEach(["read", "air", "shows", "stream"], id: \.self) { s in tick(s, on: true) }
            tick("admin", on: false)
            Text("MAKE A PAIRING CODE")
                .font(.system(size: 9, weight: .bold)).tracking(1)
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(hex: 0xE0484E), lineWidth: 1.5))
                .padding(.top, 4)
        }
    }

    private func tick(_ s: String, on: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: on ? "checkmark.square.fill" : "square")
                .font(.system(size: 11))
                .foregroundStyle(on ? Color(hex: 0xE0484E) : Color.white.opacity(0.4))
            Text(s).font(.system(size: 10, design: .monospaced)).foregroundStyle(Color.white.opacity(on ? 0.9 : 0.45))
        }
    }
}

private struct MiniCode: View {
    var body: some View {
        MiniPanel {
            Text("Type this code on the device").font(.system(size: 9)).foregroundStyle(Color.white.opacity(0.6))
            Text("482 917").font(.system(size: 22, weight: .bold, design: .monospaced)).foregroundStyle(.white)
            Text("expires in 4:58").font(.system(size: 8)).foregroundStyle(Color.white.opacity(0.45))
        }
    }
}

// MARK: - 4. Done

private struct DoneStep: View {
    @Environment(SetupFlow.self) private var flow
    @Environment(AppSettings.self) private var settings
    @Environment(AdminAccess.self) private var access

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Image(systemName: access.usesToken ? "checkmark.seal.fill" : "info.circle.fill")
                .font(.system(size: 60))
                .foregroundStyle(access.usesToken ? Brand.good : Brand.amber)
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
            StepTitle(title: access.usesToken ? "You're set" : "Almost there",
                      subtitle: access.usesToken
                          ? "This phone is paired\(access.paired?.name.map { " as \($0)" } ?? ""). Here's where things live:"
                          : "You can watch the station now. To control it, pair this phone any time: tap the banner on the Live tab, or Settings → Run setup again.")
            VStack(alignment: .leading, spacing: 16) {
                tip("dot.radiowaves.left.and.right", "Live", "Now playing, the next mix and its Shape buttons, listeners by country.")
                tip("slider.horizontal.3", "Producer", "Skip, pick the next track, takeovers, and jingle pads. Touch and hold a jingle to time it.")
                tip("chart.xyaxis.line", "Stats", "Listeners, where they come from, and what they liked.")
            }
            PrimaryButton(title: "Go to Live", systemImage: "arrow.right") {
                settings.onboarded = true
                flow.isPresented = false
            }
        }
    }

    private func tip(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Brand.pink)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(Brand.ink)
                Text(text).font(.subheadline).foregroundStyle(Brand.inkSoft).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
