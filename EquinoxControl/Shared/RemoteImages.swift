import SwiftUI

/// Album art from `/cover/<id>` (public, 512 px, cached for a day).
struct CoverArt: View {
    var url: URL?
    var size: CGFloat

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                ZStack {
                    Brand.indigoRaised
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.35))
                        .foregroundStyle(Brand.muted)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.12, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// A persona avatar inside the brand ring.
struct PersonaAvatar: View {
    var url: URL?
    var name: String?
    var size: CGFloat = 52

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Text(String((name ?? "?").prefix(1)))
                    .font(.system(size: size * 0.4, weight: .bold, design: .rounded))
                    .foregroundStyle(Brand.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Brand.indigoRaised)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .padding(3)
        .overlay(Circle().strokeBorder(Brand.ring, lineWidth: 3))
        .accessibilityElement()
        .accessibilityLabel(name ?? "Host")
    }
}
