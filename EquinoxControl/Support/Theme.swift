import SwiftUI

/// Station brand, taken from the CSS tokens on equinoxradio.app.
enum Brand {
    static let indigoDeep = Color(hex: 0x120C2E)
    static let indigo = Color(hex: 0x1A1240)
    static let indigoRaised = Color(hex: 0x2A1F5C)
    static let violet = Color(hex: 0x6B3FD4)
    static let pink = Color(hex: 0xEC4AA6)
    /// The pink one step lighter, for a selected or hovered mark.
    static let pinkLifted = Color(hex: 0xF27DBF)
    static let amber = Color(hex: 0xFF8A3D)
    static let ink = Color(hex: 0xFFF3E8)
    static let inkSoft = Color(hex: 0xC9BFE6)
    static let muted = Color(hex: 0x8F85B3)

    static let good = Color(hex: 0x4ADE80)
    static let warn = amber
    static let bad = Color(hex: 0xF87171)

    /// The logo's "O" ring.
    static let ring = AngularGradient(
        colors: [violet, pink, amber, pink, violet],
        center: .center,
        angle: .degrees(200)
    )

    static let accentLine = LinearGradient(colors: [pink, amber], startPoint: .leading, endPoint: .trailing)

    static let background = LinearGradient(
        colors: [indigoDeep, indigo],
        startPoint: .top,
        endPoint: .bottom
    )
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// A rounded panel on the indigo background.
struct Card<Content: View>: View {
    var title: String?
    var systemImage: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Label(title, systemImage: systemImage ?? "circle")
                    .labelStyle(.titleAndIcon)
                    .font(.headline)
                    .foregroundStyle(Brand.inkSoft)
                    .accessibilityAddTraits(.isHeader)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Brand.indigo, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Brand.indigoRaised, lineWidth: 1)
        )
    }
}

/// A small capsule label, e.g. a track's source.
struct Badge: View {
    var text: String
    var systemImage: String?
    var tint: Color = Brand.violet

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).imageScale(.small) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(Brand.ink)
        .background(tint.opacity(0.35), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.8), lineWidth: 1))
    }
}

/// A brand-styled empty or placeholder line.
struct QuietText: View {
    var text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Brand.muted)
    }
}

extension View {
    /// Brand background behind a whole screen.
    func brandScreen() -> some View {
        background(Brand.background.ignoresSafeArea())
            .scrollContentBackground(.hidden)
    }
}
