import SwiftUI

// MARK: - Up next and recently played

struct QueueCard: View {
    @Environment(AppSettings.self) private var settings
    var model: LiveModel
    @State private var showAllHistory = false

    var body: some View {
        Card(title: "Up next", systemImage: "text.line.first.and.arrowtriangle.forward") {
            let upcoming = model.state?.upcoming ?? []
            if upcoming.isEmpty {
                QuietText(model.djPause == .none ? "Nothing queued yet." : "Nothing queued: DJ paused while nobody's listening.")
            }
            ForEach(Array(upcoming.enumerated()), id: \.offset) { _, item in
                TrackRow(item: item, coverURL: settings.coverURL(item.subsonicID)) {
                    if item.sent == true {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(Brand.amber)
                            .accessibilityLabel("Loaded into the mixer")
                    }
                }
            }
        }

        Card(title: "Recently played", systemImage: "clock.arrow.circlepath") {
            let history = model.state?.history ?? []
            if history.isEmpty {
                QuietText("No history yet.")
            }
            ForEach(Array(history.prefix(showAllHistory ? history.count : 8).enumerated()), id: \.offset) { _, item in
                TrackRow(item: item, coverURL: settings.coverURL(item.subsonicID), showSource: false) {
                    Text(model.clock.time(item.startedAt?.date))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Brand.muted)
                }
            }
            if history.count > 8 {
                Button(showAllHistory ? "Show fewer" : "Show all \(history.count)") {
                    withAnimation { showAllHistory.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .tint(Brand.pink)
            }
        }
    }
}

private struct TrackRow<Trailing: View>: View {
    var item: QueueItem
    var coverURL: URL?
    var showSource = true
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            CoverArt(url: coverURL, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title ?? "Unknown title")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.ink)
                    .lineLimit(2)
                Text(item.artist ?? "Unknown artist")
                    .font(.footnote)
                    .foregroundStyle(Brand.inkSoft)
                    .lineLimit(1)
                if showSource {
                    SourceBadge(item: item).padding(.top, 2)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Booth feed

struct BoothFeedCard: View {
    var model: LiveModel
    @State private var showAll = false
    @State private var expanded = false

    private var messages: [SessionMessage] {
        let all = (model.session?.messages ?? []).reversed()
        return showAll ? Array(all) : all.filter(\.isOnAir)
    }

    var body: some View {
        Card(title: "Booth feed", systemImage: "mic") {
            Picker("Show", selection: $showAll) {
                Text("On air").tag(false)
                Text("Everything").tag(true)
            }
            .pickerStyle(.segmented)

            if messages.isEmpty {
                QuietText(showAll ? "No session messages." : "Nothing said on air this session yet.")
            }
            ForEach(Array(messages.prefix(expanded ? messages.count : 6).enumerated()), id: \.offset) { _, message in
                BoothMessageRow(message: message, clock: model.clock, showRole: showAll)
            }
            if messages.count > 6 {
                Button(expanded ? "Show fewer" : "Show all \(messages.count)") {
                    withAnimation { expanded.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .tint(Brand.pink)
            }
        }
    }
}

private struct BoothMessageRow: View {
    var message: SessionMessage
    var clock: StationClock
    var showRole: Bool

    /// What the listener heard: the segment text, or a pick's `say` line.
    private var text: String {
        if message.role == "dj", let say = message.meta?["say"]?.stringValue, !say.isEmpty, !showRole {
            return say
        }
        return message.text ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let speaker = message.speaker {
                    Text(speaker).font(.caption.weight(.bold)).foregroundStyle(Brand.pink)
                }
                if showRole, let role = message.role {
                    Text(role).font(.caption.weight(.semibold)).foregroundStyle(Brand.violet)
                }
                if let kind = message.kind {
                    Text(kind).font(.caption).foregroundStyle(Brand.amber)
                }
                Spacer()
                Text(clock.time(message.t?.date)).font(.caption).foregroundStyle(Brand.muted)
            }
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Brand.ink)
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Listeners and interactions

struct ListenersCard: View {
    @Environment(AdminAccess.self) private var access
    @Environment(StreamMonitor.self) private var monitor
    @Environment(CountryLookup.self) private var countries
    var model: LiveModel

    var body: some View {
        Card(title: "Listeners", systemImage: "headphones") {
            if let listeners = model.nowPlaying?.listeners {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    stat("\(listeners.current ?? 0)", monitor.isActive ? "now, including you" : "now")
                    stat("\(listeners.peak ?? 0)", "peak")
                }
            }
            if access.canPoll {
                countryCounts
                if access.allows(.admin) {
                    connections
                }
            } else {
                QuietText("Countries and connection details need this device paired (or a verified admin login).")
            }
        }

        if access.canPoll {
            if access.allows(.admin) {
                Card(title: "Requests", systemImage: "person.wave.2") {
                    requests
                }
            }
            Card(title: "Likes", systemImage: "heart") {
                likes
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading) {
            Text(value).font(.largeTitle.weight(.bold).monospacedDigit()).foregroundStyle(Brand.ink)
            Text(label).font(.caption).foregroundStyle(Brand.muted)
        }
        .accessibilityElement(children: .combine)
    }

    /// "🇦🇺 3 · 🇩🇪 1": web-player listening sessions by country over the last
    /// hour, from `/audience` (read scope, counts only, no addresses).
    @ViewBuilder private var countryCounts: some View {
        let rows = (model.audience?.countries ?? [])
            .compactMap { c -> (code: String, count: Int)? in
                guard let code = c.country, code.count == 2, let n = c.count, n > 0 else { return nil }
                return (code, n)
            }
            .sorted { $0.count > $1.count }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(rows.map { "\(CountryLookup.flag($0.code)) \($0.count)" }.joined(separator: " · "))
                    .font(.title3)
                    .foregroundStyle(Brand.ink)
                Text("Sessions by country, last hour (web player)")
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(rows.map { "\($0.code) \($0.count)" }.joined(separator: ", "))
        } else if model.audience != nil {
            QuietText("No web-player sessions in the last hour.")
        }
    }

    private var connections: some View {
        connectionRows.task(id: model.connections?.connections?.compactMap(\.ip)) {
            await countries.resolve(model.connections?.connections?.map(\.ip) ?? [])
        }
    }

    @ViewBuilder private var connectionRows: some View {
        if let error = model.connectionsError {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(Brand.amber)
        }
        if let rows = model.connections?.connections {
            if rows.isEmpty {
                QuietText("No open stream connections.")
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(ListenerDisplay.device(from: row.userAgent))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Brand.ink)
                            if MonitorIdentity.isOwnConnection(userAgent: row.userAgent) {
                                Badge(text: "You · this iPhone", systemImage: "person.fill", tint: Brand.pink)
                            }
                        }
                        Text([row.mount, ListenerDisplay.address(row.ip), countries.country(for: row.ip).map(CountryLookup.label)]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(Brand.inkSoft)
                    }
                    Spacer()
                    Text(Durations.short(row.connectedSeconds ?? 0))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Brand.muted)
                }
                .accessibilityElement(children: .combine)
            }
            if rows.contains(where: { countries.country(for: $0.ip) != nil }) {
                Text(CountryLookup.attribution).font(.caption2).foregroundStyle(Brand.muted)
            }
            if rows.contains(where: { $0.ip.map(ListenerDisplay.isProxyHop) ?? false }) {
                Text("Addresses show as “via proxy” until the nginx and Caddy changes in the proxy proposal land.")
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
            }
        } else if model.connectionsError == nil {
            ProgressView().tint(Brand.inkSoft)
        }
    }

    @ViewBuilder private var requests: some View {
        let items = Array((model.requests?.requests ?? []).prefix(5))
        if items.isEmpty {
            QuietText(model.requests == nil ? "Loading…" : "No requests yet.")
        }
        ForEach(Array(items.enumerated()), id: \.offset) { _, request in
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("“\(request.text ?? "")”")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Brand.ink)
                        .lineLimit(2)
                    Spacer()
                    Text(model.clock.dayAndTime(request.t?.date))
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                }
                HStack(spacing: 6) {
                    requestStatus(request.status)
                    if let track = request.track, let title = track.title {
                        Text("→ \(title)\(track.artist.map { " · \($0)" } ?? "")")
                            .font(.footnote)
                            .foregroundStyle(Brand.inkSoft)
                            .lineLimit(1)
                    } else if let message = request.message {
                        Text(message).font(.footnote).foregroundStyle(Brand.inkSoft).lineLimit(2)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func requestStatus(_ status: String?) -> some View {
        switch status {
        case "resolved": Badge(text: "Picked", systemImage: "checkmark", tint: Brand.good)
        case "pending": Badge(text: "Pending", systemImage: "hourglass", tint: Brand.amber)
        case "failed": Badge(text: "Failed", systemImage: "xmark", tint: Brand.bad)
        default: Badge(text: status ?? "Unknown", tint: Brand.muted)
        }
    }

    @ViewBuilder private var likes: some View {
        if let totals = model.likes?.totals {
            Text("\(totals.total ?? 0) likes across \(totals.songs ?? 0) songs")
                .font(.subheadline)
                .foregroundStyle(Brand.inkSoft)
        }
        let recent = Array((model.likes?.recent ?? []).prefix(5))
        if recent.isEmpty {
            QuietText(model.likes == nil ? "Loading…" : "No likes yet.")
        }
        ForEach(Array(recent.enumerated()), id: \.offset) { _, like in
            HStack {
                Image(systemName: "heart.fill").foregroundStyle(Brand.pink).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(like.title ?? "Unknown").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink).lineLimit(1)
                    Text(like.artist ?? "").font(.caption).foregroundStyle(Brand.inkSoft).lineLimit(1)
                }
                Spacer()
                Text(model.clock.dayAndTime(like.likedAt?.date)).font(.caption).foregroundStyle(Brand.muted)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
