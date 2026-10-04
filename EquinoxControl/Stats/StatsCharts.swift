import Charts
import SwiftUI

// Chart pieces for the Stats tab. One data hue (Brand.pink, validated against
// the indigo surface), hairline grids one step off the surface, text in ink
// tokens, status colours only where they mean good/warning/bad.

/// A label, a value, and an optional note.
struct StatTile: View {
    var label: String
    var value: String
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Brand.muted)
            Text(value).font(.title2.weight(.semibold)).foregroundStyle(Brand.ink)
                .lineLimit(1).minimumScaleFactor(0.7)
            if let note {
                Text(note).font(.caption2).foregroundStyle(Brand.inkSoft).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Ranked horizontal bars with the value at each bar's tip. Every value is
/// labelled, so no hover layer is needed. Past `limit` rows the tail folds into "Other".
struct RankedBars: View {
    struct Row: Identifiable, Hashable {
        var label: String
        var value: Int
        var id: String { label }
    }

    var rows: [Row]
    var limit = 8

    private var shown: [Row] {
        let sorted = rows.sorted { $0.value > $1.value }
        guard sorted.count > limit else { return sorted }
        let other = sorted.dropFirst(limit - 1).reduce(0) { $0 + $1.value }
        return Array(sorted.prefix(limit - 1)) + [Row(label: "Other", value: other)]
    }

    var body: some View {
        let rows = shown
        let top = max(rows.map(\.value).max() ?? 1, 1)
        if Set(rows.map(\.value)).count <= 1 && rows.count > 1 {
            // Equal values: bars would all be the same length and say nothing.
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows) { row in
                    HStack {
                        Text(row.label).font(.footnote).foregroundStyle(Brand.inkSoft).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(row.value.formatted()).font(.caption.monospacedDigit()).foregroundStyle(Brand.ink)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            bars(rows, top: top)
        }
    }

    private func bars(_ rows: [Row], top: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(rows) { row in
                // Label on its own line, so long names (countries, song titles) aren't cut short.
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.label)
                        .font(.footnote)
                        .foregroundStyle(Brand.inkSoft)
                        .lineLimit(1)
                    GeometryReader { geo in
                        HStack(spacing: 6) {
                            UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4)
                                .fill(Brand.pink)
                                .frame(width: max(2, (geo.size.width - 44) * CGFloat(row.value) / CGFloat(top)))
                            Text(row.value.formatted())
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Brand.ink)
                                .fixedSize()
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: 14)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.label)
                .accessibilityValue(row.value.formatted())
            }
        }
    }
}

/// A ratio against a limit: the fill carries severity, the track is a quieter step.
struct Meter: View {
    enum Level { case ok, warning, danger }

    var label: String
    var valueText: String
    var fraction: Double
    var level: Level

    private var tint: Color {
        switch level {
        case .ok: Brand.pink
        case .warning: Brand.warn
        case .danger: Brand.bad
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.footnote).foregroundStyle(Brand.inkSoft)
                Spacer()
                if level != .ok {
                    Image(systemName: level == .danger ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
                Text(valueText).font(.footnote.monospacedDigit().weight(.semibold)).foregroundStyle(Brand.ink)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.18))
                    Capsule().fill(tint).frame(width: geo.size.width * min(max(fraction, 0), 1))
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(valueText + (level == .ok ? "" : level == .warning ? ", warning" : ", critical"))
    }
}

/// Listener count over time: a 2 px line with a 10% wash, a crosshair readout,
/// and the peak labelled.
struct ListenerChart: View {
    var points: [StatsModel.ListenerPoint]
    var peak: StatsModel.ListenerPoint?
    var clock: StationClock
    var spansDays: Bool

    @State private var selected: Date?

    private var selectedPoint: StatsModel.ListenerPoint? {
        guard let selected else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected)) }
    }

    private var yTop: Int { max((peak?.count ?? 0) + 1, 2) }

    private func nearEnd(_ date: Date) -> Bool {
        guard let first = points.first?.date, let last = points.last?.date, last > first else { return false }
        return last.timeIntervalSince(date) < last.timeIntervalSince(first) * 0.12
    }

    var body: some View {
        Chart {
            ForEach(points) { p in
                AreaMark(x: .value("Time", p.date), y: .value("Listeners", p.count))
                    .foregroundStyle(Brand.pink.opacity(0.10))
                    .interpolationMethod(.stepEnd)
                LineMark(x: .value("Time", p.date), y: .value("Listeners", p.count))
                    .foregroundStyle(Brand.pink)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.stepEnd)
            }
            if let peak, selectedPoint == nil, peak.count > 0 {
                PointMark(x: .value("Time", peak.date), y: .value("Listeners", peak.count))
                    .symbolSize(70)
                    .foregroundStyle(Brand.pink)
                    .annotation(position: .top, alignment: .center, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        Text("Peak \(peak.count) · \(spansDays ? clock.dayAndTime(peak.date) : clock.time(peak.date))")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Brand.ink)
                    }
            }
            if let p = selectedPoint {
                RuleMark(x: .value("Time", p.date))
                    .foregroundStyle(Brand.muted)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, alignment: .center, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        VStack(spacing: 1) {
                            Text("\(p.count)").font(.callout.weight(.bold)).foregroundStyle(Brand.ink)
                            Text(spansDays ? clock.dayAndTime(p.date) : clock.time(p.date))
                                .font(.caption2).foregroundStyle(Brand.inkSoft)
                        }
                        .padding(6)
                        .background(Brand.indigoRaised, in: RoundedRectangle(cornerRadius: 8))
                    }
                PointMark(x: .value("Time", p.date), y: .value("Listeners", p.count))
                    .symbolSize(70)
                    .foregroundStyle(Brand.pink)
            }
        }
        .chartXSelection(value: $selected)
        .chartYScale(domain: 0...yTop)
        .chartYAxis {
            AxisMarks(position: .leading, values: .stride(by: Double(max(1, yTop / 4)))) {
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Brand.indigoRaised)
                AxisValueLabel().foregroundStyle(Brand.muted)
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                // Skip a label so close to the right edge that it would be clipped.
                if let date = value.as(Date.self), !nearEnd(date) {
                    AxisValueLabel {
                        Text(spansDays ? clock.dayAndTime(date) : clock.time(date))
                    }
                    .foregroundStyle(Brand.muted)
                }
            }
        }
        .frame(height: 190)
        .padding(.top, 18)
        .accessibilityLabel("Listeners over time")
    }
}

/// Sessions per UTC day: columns ≤ 24 px with 4 px rounded tops, the busiest day labelled.
struct SessionsByDayChart: View {
    var days: [AudienceResponse.Day]

    @State private var selected: String?

    private var rows: [(date: String, sessions: Int)] {
        days.compactMap { d in d.date.map { ($0, d.sessions ?? 0) } }
    }

    var body: some View {
        let rows = self.rows
        let busiest = rows.max { $0.sessions < $1.sessions }
        Chart {
            ForEach(rows, id: \.date) { row in
                BarMark(x: .value("Day", row.date), y: .value("Sessions", row.sessions), width: .ratio(0.6))
                    .foregroundStyle(row.date == selected ? Brand.pinkLifted : Brand.pink)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .annotation(position: .top, spacing: 2) {
                        if row.date == selected || (selected == nil && row.date == busiest?.date) {
                            Text("\(row.sessions)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Brand.ink)
                        }
                    }
            }
        }
        .chartXSelection(value: $selected)
        .chartXAxis {
            AxisMarks(values: axisDates(rows.map(\.date))) { value in
                AxisValueLabel {
                    if let s = value.as(String.self) { Text(shortDay(s)) }
                }
                .foregroundStyle(Brand.muted)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) {
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Brand.indigoRaised)
                AxisValueLabel().foregroundStyle(Brand.muted)
            }
        }
        .frame(height: 160)
        .padding(.top, 14)
    }

    /// About four evenly spaced labels.
    private func axisDates(_ all: [String]) -> [String] {
        guard all.count > 4 else { return all }
        let step = max(1, all.count / 4)
        // Offset by half a step so no label sits on the chart's edge and gets cut.
        return all.enumerated().filter { ($0.offset + step / 2) % step == 0 }.map(\.element)
    }

    private func shortDay(_ iso: String) -> String {
        let parts = iso.split(separator: "-")
        guard parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]) else { return iso }
        return "\(d)/\(m)"
    }
}
