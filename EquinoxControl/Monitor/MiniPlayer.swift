import SwiftUI

/// The Monitor bar, pinned above the tab bar on every tab.
struct MiniPlayer: View {
    @Environment(StreamMonitor.self) private var monitor
    @Environment(AppSettings.self) private var settings

    var body: some View {
        HStack(spacing: 12) {
            CoverArt(url: settings.coverURL(monitor.heard?.subsonicID), size: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(caption)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(captionTint)
                Text(primary)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.ink)
                    .lineLimit(1)
                if let secondary {
                    Text(secondary)
                        .font(.caption)
                        .foregroundStyle(Brand.inkSoft)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Button {
                monitor.toggle()
            } label: {
                ZStack {
                    Circle().strokeBorder(Brand.ring, lineWidth: 3)
                    if monitor.phase == .connecting {
                        ProgressView().tint(Brand.ink)
                    } else {
                        Image(systemName: monitor.isActive ? "stop.fill" : "play.fill")
                            .font(.title3)
                            .foregroundStyle(Brand.ink)
                    }
                }
                .frame(width: 48, height: 48)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(monitor.isActive ? "Stop monitor" : "Play live stream")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Brand.indigo.opacity(0.92), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Brand.indigoRaised))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
    }

    private var caption: String {
        switch monitor.phase {
        case .stopped: "MONITOR"
        case .connecting: "CONNECTING…"
        case .failed: "MONITOR STOPPED"
        case .playing:
            if let lag = monitor.lagSeconds {
                "YOU'RE HEARING · ~\(Int(lag)) S BEHIND LIVE"
            } else {
                "YOU'RE HEARING"
            }
        }
    }

    private var captionTint: Color {
        switch monitor.phase {
        case .failed: Brand.bad
        case .playing: Brand.pink
        default: Brand.muted
        }
    }

    private var primary: String {
        switch monitor.phase {
        case .stopped: "Listen to the live stream"
        case .failed(let message): message
        case .connecting, .playing:
            [monitor.heard?.title, monitor.heard?.artist].compactMap { $0 }.joined(separator: " · ").nonEmpty ?? "Equinox Radio"
        }
    }

    /// The live edge, when it's already moved on from what you're hearing.
    private var secondary: String? {
        switch monitor.phase {
        case .stopped:
            return "Counts as a listener, so the DJ wakes up"
        case .playing:
            guard let live = monitor.liveEdge?.title, live != monitor.heard?.title else { return nil }
            return "On air at the live edge: \(live)"
        default:
            return nil
        }
    }
}

extension View {
    /// Pins the Monitor bar above the tab bar.
    func monitorBar() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayer() }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
