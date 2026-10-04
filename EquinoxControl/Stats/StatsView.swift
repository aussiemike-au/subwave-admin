import SwiftUI

struct StatsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AdminAccess.self) private var access
    @Environment(AppLock.self) private var lock
    @Environment(\.scenePhase) private var scenePhase

    @Bindable var model: StatsModel
    var openSettings: () -> Void

    private var loadKey: String? {
        #if DEBUG
        let canLoad = access.canPoll || StatsModel.fixtureDir != nil
        #else
        let canLoad = access.canPoll
        #endif
        guard scenePhase == .active, lock.isUnlocked, canLoad else { return nil }
        return "\(settings.apiBaseURL)|\(model.range.rawValue)"
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    AdminBanner(openSettings: openSettings)

                    // One filter row; it scopes everything below.
                    Picker("Range", selection: $model.range) {
                        ForEach(StatsModel.Range.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    ForEach(model.errors, id: \.self) { error in
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Brand.amber)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Group {
                        ListenersSection(model: model).id("listeners")
                        AudienceSection(model: model).id("audience")
                        ConnectionsSection(model: model).id("connections")
                        InteractionsSection(model: model).id("interactions")
                        BrainSection(stats: model.stats).id("brain")
                    }
                    // Refetch keeps the frame: dim the old render, don't blank it.
                    .opacity(model.isLoading && model.loadedRange != model.range ? 0.5 : 1)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable { await model.load() }
            .brandScreen()
            .navigationTitle("Stats")
            #if DEBUG
            // `-scrollTo audience` etc., for simulator checks.
            .task {
                guard let target = UserDefaults.standard.string(forKey: "scrollTo") else { return }
                try? await Task.sleep(for: .seconds(1))
                proxy.scrollTo(target, anchor: .top)
            }
            #endif
            }
        }
        .task(id: loadKey) {
            guard loadKey != nil else { return }
            await model.run()
        }
    }
}

// MARK: - Listeners

private struct ListenersSection: View {
    let model: StatsModel

    var body: some View {
        let points = model.listenerSeries
        let peak = model.listenerPeak
        let range = model.loadedRange ?? model.range
        Card(title: "Listeners", systemImage: "headphones") {
            HStack {
                StatTile(label: "Now", value: model.listeners?.current.map(String.init) ?? "—")
                StatTile(label: range.listenersTruncated ? "Peak, last 7 d" : "Peak, \(range.label)",
                         value: peak.map { String($0.count) } ?? "—",
                         note: peak.map { range == .hour || range == .day ? model.clock.time($0.date) : model.clock.dayAndTime($0.date) })
            }
            if points.isEmpty {
                QuietText(model.listeners == nil ? "Loading…" : "No samples in this range.")
            } else {
                ListenerChart(points: points, peak: peak, clock: model.clock, spansDays: range.rawValue > StatsModel.Range.day.rawValue)
                Text(caption(range))
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
                DataTable(rows: tableRows(points, range: range))
            }
        }
    }

    private func caption(_ range: StatsModel.Range) -> String {
        let bucket = range.bucketSeconds >= 3600 ? "hour" : range.bucketSeconds >= 300 ? "5 min" : "minute"
        let base = "Highest count in each \(bucket). Drag across the chart to read a time."
        return range.listenersTruncated ? base + " Listener history keeps 7 days, so this shows the last 7." : base
    }

    /// A readable table twin: hourly or daily peaks, not every bucket.
    private func tableRows(_ points: [StatsModel.ListenerPoint], range: StatsModel.Range) -> [(String, String)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = model.clock.timeZone
        let byDay = range.rawValue > StatsModel.Range.day.rawValue
        var peaks: [Date: Int] = [:]
        for p in points {
            let key = byDay
                ? calendar.startOfDay(for: p.date)
                : calendar.dateInterval(of: .hour, for: p.date)?.start ?? p.date
            peaks[key] = max(peaks[key] ?? 0, p.count)
        }
        return peaks.sorted { $0.key > $1.key }.map { (byDay ? model.clock.dayAndTime($0.key) : model.clock.time($0.key), "\($0.value)") }
    }
}

/// The table twin for a chart, behind a disclosure.
private struct DataTable: View {
    var rows: [(String, String)]
    @State private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(spacing: 4) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack {
                        Text(row.0).foregroundStyle(Brand.inkSoft)
                        Spacer()
                        Text(row.1).monospacedDigit().foregroundStyle(Brand.ink)
                    }
                    .font(.caption)
                }
            }
            .padding(.top, 6)
        } label: {
            Text("Show as table").font(.caption.weight(.semibold)).foregroundStyle(Brand.inkSoft)
        }
        .tint(Brand.inkSoft)
    }
}

// MARK: - Audience

private struct AudienceSection: View {
    let model: StatsModel

    var body: some View {
        Card(title: "Audience", systemImage: "globe") {
            if let audience = model.audience {
                let range = model.loadedRange ?? model.range
                StatTile(label: "Sessions, \(range.label)", value: (audience.sessions ?? 0).formatted())
                if let days = audience.days, days.count >= 3 {
                    SessionsByDayChart(days: days)
                    DataTable(rows: days.reversed().map { ($0.date ?? "", "\($0.sessions ?? 0)") })
                }
                section("Countries")
                RankedBars(rows: (audience.countries ?? []).map { .init(label: countryName($0.country), value: $0.count ?? 0) })
                section("Referrers")
                RankedBars(rows: (audience.referrers ?? []).map { .init(label: referrerName($0.source), value: $0.count ?? 0) })
                section("Pages")
                RankedBars(rows: (audience.paths ?? []).map { .init(label: $0.path ?? "—", value: $0.count ?? 0) }, limit: 5)
                Text(caption(range))
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
            } else {
                QuietText("Loading…")
            }
        }
    }

    private func caption(_ range: StatsModel.Range) -> String {
        var text = "Sub Wave player and apps only: the landing page doesn't send the session beacon yet. Days are UTC."
        if range == .sixtyDays { text += " Only 60 days are kept." }
        return text
    }

    private func section(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Brand.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private func countryName(_ code: String?) -> String {
        guard let code, code.count == 2 else { return code ?? "Unknown" }
        let flag = code.uppercased().unicodeScalars
            .compactMap { UnicodeScalar(127_397 + $0.value) }
            .map(String.init).joined()
        let name = Locale.current.localizedString(forRegionCode: code) ?? code
        return "\(flag) \(name)"
    }

    private func referrerName(_ source: String?) -> String {
        switch source {
        case nil: "Unknown"
        case "direct": "Direct"
        case "app-ios": "iOS app"
        case "app-android": "Android app"
        case "desktop": "Desktop app"
        case let s? where ListenerDisplay.isProxyHop(s): "Home network"
        case let s?: s
        }
    }
}

// MARK: - Live connections

private struct ConnectionsSection: View {
    let model: StatsModel
    @Environment(CountryLookup.self) private var countries

    var body: some View {
        card.task(id: model.connections?.connections?.compactMap(\.ip)) {
            await countries.resolve(model.connections?.connections?.map(\.ip) ?? [])
        }
    }

    private var card: some View {
        Card(title: "Live connections", systemImage: "dot.radiowaves.left.and.right") {
            if let rows = model.connections?.connections {
                if rows.isEmpty { QuietText("No open stream connections.") }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(ListenerDisplay.device(from: row.userAgent))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Brand.ink)
                                if MonitorIdentity.isOwnConnection(userAgent: row.userAgent) {
                                    Badge(text: "You", systemImage: "person.fill", tint: Brand.pink)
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
                Text(rows.contains { countries.country(for: $0.ip) != nil }
                     ? CountryLookup.attribution + "."
                     : "Countries come from the ops bridge once real addresses arrive (proxy Changes 2–3 are parked, so every address is the proxy today).")
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
            } else {
                QuietText("Loading…")
            }
        }
    }
}

// MARK: - Interactions

private struct InteractionsSection: View {
    let model: StatsModel

    var body: some View {
        Card(title: "Interactions", systemImage: "person.wave.2") {
            if let r = model.stats?.requests {
                HStack {
                    StatTile(label: "Requests", value: (r.count ?? 0).formatted(), note: "last \(r.window ?? 150)")
                    StatTile(label: "Picked", value: percent(r.successRate), note: "\(r.failed ?? 0) failed")
                    StatTile(label: "Typical wait", value: seconds(r.latency?.p50), note: "p95 \(seconds(r.latency?.p95))")
                }
                RankedBars(rows: (r.byPath ?? []).map { .init(label: requestPath($0.path), value: $0.count ?? 0) }, limit: 5)
            }
            if let likes = model.likes {
                Divider().overlay(Brand.indigoRaised)
                StatTile(label: "Likes", value: (likes.totals?.total ?? 0).formatted(), note: "across \(likes.totals?.songs ?? 0) songs, all time")
                RankedBars(rows: (likes.top ?? []).prefix(5).map {
                    .init(label: [$0.track?.title, $0.track?.artist].compactMap { $0 }.joined(separator: " · "), value: $0.count ?? 0)
                }, limit: 5)
            }
            if model.stats == nil && model.likes == nil { QuietText("Loading…") }
        }
    }

    private func requestPath(_ path: String?) -> String {
        switch path {
        case "agent": "AI DJ"
        case "cascade": "Search fallback"
        case "more-like-this": "More like this"
        case let p?: p
        case nil: "Unknown"
        }
    }
}

// MARK: - Station brain

private struct BrainSection: View {
    let stats: StatsResponse?

    var body: some View {
        Card(title: "Station brain", systemImage: "brain") {
            if let llm = stats?.llm {
                Text("LLM · \(llm.activeModel ?? "unknown model")").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
                HStack {
                    StatTile(label: "Calls", value: (llm.count ?? 0).formatted(), note: "\(llm.failed ?? 0) failed")
                    StatTile(label: "Latency p50", value: seconds(llm.latency?.p50), note: "p95 \(seconds(llm.latency?.p95))")
                    StatTile(label: "Tokens", value: compact(llm.tokens?.total), note: "in this window")
                }
                if let p95 = llm.latency?.p95, let timeout = llm.agentTimeoutMs, timeout > 0 {
                    let f = p95 / timeout
                    Meter(label: "p95 latency vs \(seconds(timeout)) timeout", valueText: "\(Int((f * 100).rounded()))%",
                          fraction: f, level: f >= 0.9 ? .danger : f >= 0.6 ? .warning : .ok)
                }
                budget(llm.budget)
                RankedBars(rows: (llm.byKind ?? []).map { .init(label: llmKind($0.kind), value: $0.count ?? 0) }, limit: 6)
            }

            if let tts = stats?.tts {
                Divider().overlay(Brand.indigoRaised)
                Text("Voice (TTS)").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
                HStack {
                    StatTile(label: "Calls", value: (tts.count ?? 0).formatted(), note: "\(tts.failed ?? 0) failed")
                    StatTile(label: "Latency p50", value: seconds(tts.latency?.p50), note: "p95 \(seconds(tts.latency?.p95))")
                    StatTile(label: "Fell back", value: percent(tts.fallbackRate), note: (tts.fellBack ?? 0) == 1 ? "1 call" : "\(tts.fellBack ?? 0) calls")
                }
                if let rate = tts.fallbackRate, rate > 0 {
                    Label("RunPod fell back to ElevenLabs on \(tts.fellBack ?? 0) of \(tts.count ?? 0) calls.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(rate >= 0.1 ? Brand.bad : Brand.warn)
                }
                RankedBars(rows: (tts.byEngine ?? []).map { .init(label: engineName($0.engine), value: $0.count ?? 0) }, limit: 4)
            }

            if stats != nil {
                Text("LLM and voice figures cover the last 120 calls since the controller last restarted. The token budget is today's tally (UTC).")
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
            } else {
                QuietText("Loading…")
            }
        }
    }

    @ViewBuilder private func budget(_ budget: StatsResponse.LLM.Budget?) -> some View {
        if let budget {
            if budget.enabled == true, let cap = budget.cap, cap > 0 {
                let used = Double(budget.usedToday ?? 0)
                let f = used / Double(cap)
                let soft = (budget.softPct ?? 80) / 100
                Meter(label: "Token budget today (UTC)", valueText: "\(compact(budget.usedToday)) of \(compact(cap))",
                      fraction: f, level: f >= 1 ? .danger : f >= soft ? .warning : .ok)
            } else {
                HStack {
                    Text("Tokens today (UTC)").font(.footnote).foregroundStyle(Brand.inkSoft)
                    Spacer()
                    Text("\(compact(budget.usedToday)) · no cap").font(.footnote.monospacedDigit()).foregroundStyle(Brand.ink)
                }
            }
        }
    }

    private func llmKind(_ kind: String?) -> String {
        switch kind {
        case "djAgentPick": "Track picks"
        case "djAgentSegment": "Segments"
        case "generateStationId": "Station IDs"
        case "generatePersonaLink": "Links"
        case "generateHourlyTime": "Time checks"
        case "generateProgrammeFeature": "Features"
        case "generateProgrammeIntro": "Show intros"
        case "generateProgrammePlan": "Show plans"
        case let k?: k
        case nil: "Other"
        }
    }

    private func engineName(_ engine: String?) -> String {
        switch engine {
        case "remote": "RunPod (remote)"
        case "cloud": "ElevenLabs (cloud)"
        case "piper": "Piper (local)"
        case let e?: e
        case nil: "Unknown"
        }
    }
}

// MARK: - Formatting

private func seconds(_ ms: Double?) -> String {
    guard let ms else { return "—" }
    let s = ms / 1000
    return s < 10 ? String(format: "%.1f s", s) : Durations.short(s)
}

private func percent(_ rate: Double?) -> String {
    guard let rate else { return "—" }
    return rate.formatted(.percent.precision(.fractionLength(rate < 0.1 && rate > 0 ? 1 : 0)))
}

private func compact(_ n: Int?) -> String {
    guard let n else { return "—" }
    return n.formatted(.number.notation(.compactName))
}
