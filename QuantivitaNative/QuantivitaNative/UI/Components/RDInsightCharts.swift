import Accessibility
import Charts
import SwiftUI

// Shared Insights chart components (docs/design/insights/PROMPT.md §2). Each screen in
// screens 47–50 uses these instead of building its own chart, so axes, bands, selection
// and accessibility behave the same everywhere.

/// Stable / Better / Watch label. Only colored when a change is outside normal variation.
struct RDStatusChip: View {
    enum Kind { case stable, better, watch, calibrating }
    let kind: Kind
    let text: String

    var body: some View {
        Text(text)
            .font(RDFont.captionBold())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(foreground)
            .background(background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var foreground: Color {
        switch kind {
        case .stable, .calibrating: RDColor.mutedAlt
        case .better: RDColor.mind
        case .watch: RDColor.warningText
        }
    }

    private var background: Color {
        switch kind {
        case .stable, .calibrating: RDColor.separator
        case .better: RDColor.mindTint
        case .watch: RDColor.warningTint
        }
    }
}

extension RDStatusChip {
    /// Chip for a period-over-period change. `change` is nil when it is within normal
    /// variation (BaselineEngine.significantChange).
    init(change: Double?, goodDirection: BiomarkerGoodDirection, unit: String, fractionDigits: Int = 0) {
        guard let change else { self.init(kind: .stable, text: "Stable"); return }
        let amount = abs(change).formatted(.number.precision(.fractionLength(fractionDigits)))
        let better = goodDirection.isImprovement(change: change)
        self.init(kind: better ? .better : .watch, text: "\(change >= 0 ? "↑" : "↓") \(amount) \(unit) · \(better ? "better" : "watch")")
    }
}

/// Plus/minus bars around a zero line, one row per factor, with the total underneath
/// (Body Battery's "Why 58?", screen 47).
struct RDContributionBars: View {
    let factors: [BodyBatteryFactor]
    let total: Int
    var footnote: String?

    private var maxMagnitude: Double { max(factors.map { abs($0.points) }.max() ?? 1, 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: RDSpacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Why \(total)?").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                Spacer()
                Text("points").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            ForEach(factors, id: \.label) { factor in
                HStack(spacing: RDSpacing.sm) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(factor.label).font(RDFont.captionBold()).foregroundStyle(RDColor.ink).lineLimit(1).minimumScaleFactor(0.8)
                        Text(factor.detail).font(RDFont.sized(12)).foregroundStyle(RDColor.muted).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(width: 120, alignment: .leading)
                    bar(for: factor.points)
                    Text("\(factor.points >= 0 ? "+" : "−")\(Int(abs(factor.points).rounded()))")
                        .font(RDFont.captionBold())
                        .foregroundStyle(factor.points >= 0 ? RDColor.mind : RDColor.warningText)
                        .frame(width: 36, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(factor.label), \(factor.points >= 0 ? "plus" : "minus") \(Int(abs(factor.points).rounded())) points, \(factor.detail)")
            }
            Divider()
            HStack {
                if let footnote { Text(footnote).font(RDFont.sized(12)).foregroundStyle(RDColor.muted) }
                Spacer()
                Text("= \(total)").font(RDFont.captionBold()).foregroundStyle(RDColor.ink)
            }
        }
    }

    private func bar(for points: Double) -> some View {
        GeometryReader { proxy in
            let half = proxy.size.width / 2
            let width = half * abs(points) / maxMagnitude
            ZStack(alignment: .leading) {
                Rectangle().fill(RDColor.separatorStrong).frame(width: 1).offset(x: half)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(points >= 0 ? RDColor.mind : RDColor.warningText.opacity(0.75))
                    .frame(width: width, height: 10)
                    .offset(x: points >= 0 ? half : half - width)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 18)
    }
}

/// One vital against its normal range: a track, the range highlighted, a dot for the
/// value (screen 47, "Last night").
struct RDRangeDotRow: View {
    let name: String
    let valueText: String
    let value: Double?
    let range: NormalRange?

    private var domain: ClosedRange<Double>? {
        guard let range else { return nil }
        let width = max(range.upper - range.lower, 0.0001)
        let low = min(range.lower - width * 0.75, value ?? range.lower)
        let high = max(range.upper + width * 0.75, value ?? range.upper)
        return low...high
    }

    var body: some View {
        HStack(spacing: RDSpacing.sm) {
            Text(name).font(RDFont.captionBold()).foregroundStyle(value == nil ? RDColor.muted : RDColor.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: 96, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(RDColor.separator).frame(height: 6)
                    if let range, let domain {
                        let span = domain.upperBound - domain.lowerBound
                        let x0 = proxy.size.width * (range.lower - domain.lowerBound) / span
                        let x1 = proxy.size.width * (range.upper - domain.lowerBound) / span
                        Capsule().fill(RDColor.mind.opacity(0.35)).frame(width: max(x1 - x0, 4), height: 6).offset(x: x0)
                        if let value {
                            let x = proxy.size.width * (value - domain.lowerBound) / span
                            Circle()
                                .fill(range.contains(value) ? RDColor.mind : RDColor.warningText)
                                .overlay(Circle().stroke(RDColor.surface, lineWidth: 2))
                                .frame(width: 14, height: 14)
                                .offset(x: min(max(x - 7, 0), proxy.size.width - 14))
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 18)
            Text(value == nil ? "No data" : valueText)
                .font(RDFont.captionBold())
                .foregroundStyle(value == nil ? RDColor.muted : RDColor.ink)
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(width: 72, alignment: .trailing)
        }
        .frame(minHeight: 34)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard value != nil else { return "\(name), no data" }
        guard let range, let value else { return "\(name), \(valueText)" }
        return "\(name), \(valueText), \(range.contains(value) ? "within" : "outside") your normal range"
    }
}

/// A daily metric over time against its personal normal range: the band, a 7-day average
/// line, a dot per day, and optionally the previous period as a dashed grey line.
/// `compact` = tile sparkline (no axes, no selection).
struct RDBaselineBandChart: View {
    let title: String
    let unit: String
    let daily: [BiomarkerSample]
    var rolling: [BiomarkerSample] = []
    var range: NormalRange?
    /// Previous period, already shifted onto this period's dates.
    var previous: [BiomarkerSample] = []
    var color: Color = RDColor.health
    var compact = false
    var fractionDigits = 0

    @State private var selection: Date?

    private var yDomain: ClosedRange<Double> {
        var values = daily.map(\.value) + rolling.map(\.value) + previous.map(\.value)
        if let range { values += [range.lower, range.upper] }
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        let pad = max((high - low) * 0.12, abs(high) * 0.01, 0.1)
        return (low - pad)...(high + pad)
    }

    private var selectedSample: BiomarkerSample? {
        guard let selection else { return nil }
        return daily.min { abs($0.date.timeIntervalSince(selection)) < abs($1.date.timeIntervalSince(selection)) }
    }

    private func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(fractionDigits)))
    }

    var body: some View {
        chart
            .chartYScale(domain: yDomain)
            .accessibilityChartDescriptor(self)
            .accessibilityLabel(accessibilitySummary)
    }

    @ViewBuilder private var chart: some View {
        let base = Chart {
            if let range, let first = (daily.first ?? rolling.first)?.date, let last = (daily.last ?? rolling.last)?.date {
                RectangleMark(xStart: .value("Start", first), xEnd: .value("End", last), yStart: .value("Low", range.lower), yEnd: .value("High", range.upper))
                    .foregroundStyle(color.opacity(0.12))
            }
            ForEach(previous) { sample in
                LineMark(x: .value("Date", sample.date), y: .value("Previous", sample.value), series: .value("Series", "Previous"))
                    .foregroundStyle(RDColor.inactiveBorder)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            if !compact {
                ForEach(daily) { sample in
                    PointMark(x: .value("Date", sample.date), y: .value(title, sample.value))
                        .foregroundStyle(color.opacity(0.45))
                        .symbolSize(22)
                }
            }
            ForEach(compact && rolling.isEmpty ? daily : rolling) { sample in
                LineMark(x: .value("Date", sample.date), y: .value("Average", sample.value), series: .value("Series", "Average"))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: compact ? 2 : 2.5, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            if let selected = selectedSample, !compact {
                RuleMark(x: .value("Selected", selected.date))
                    .foregroundStyle(RDColor.ink.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text("\(selected.date.formatted(.dateTime.day().month(.abbreviated))) · \(format(selected.value)) \(unit)")
                            .font(RDFont.captionBold())
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(RDColor.surface, in: RoundedRectangle(cornerRadius: 8))
                            .shadow(color: .black.opacity(0.08), radius: 3)
                    }
            }
        }
        if compact {
            base.chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 44)
        } else {
            base
                .chartXSelection(value: $selection)
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
                .frame(height: 150)
        }
    }

    private var accessibilitySummary: String {
        var parts = ["\(title) chart"]
        if let latest = (rolling.last ?? daily.last) { parts.append("latest \(format(latest.value)) \(unit)") }
        if let range { parts.append("normal range \(format(range.lower)) to \(format(range.upper)) \(unit)") }
        return parts.joined(separator: ", ")
    }
}

extension RDBaselineBandChart: AXChartDescriptorRepresentable {
    func makeChartDescriptor() -> AXChartDescriptor {
        let dates = daily.map(\.date)
        let values = daily.map(\.value)
        let xAxis = AXNumericDataAxisDescriptor(
            title: "Date",
            range: (dates.first?.timeIntervalSince1970 ?? 0)...(max(dates.last?.timeIntervalSince1970 ?? 1, (dates.first?.timeIntervalSince1970 ?? 0) + 1)),
            gridlinePositions: []
        ) { Date(timeIntervalSince1970: $0).formatted(date: .abbreviated, time: .omitted) }
        let yAxis = AXNumericDataAxisDescriptor(
            title: "\(title) (\(unit))",
            range: (values.min() ?? 0)...(max(values.max() ?? 1, (values.min() ?? 0) + 1)),
            gridlinePositions: []
        ) { "\($0.formatted(.number.precision(.fractionLength(fractionDigits)))) \(unit)" }
        let series = AXDataSeriesDescriptor(name: title, isContinuous: true, dataPoints: daily.map { AXDataPoint(x: $0.date.timeIntervalSince1970, y: $0.value) })
        return AXChartDescriptor(title: title, summary: accessibilitySummary, xAxis: xAxis, yAxis: yAxis, additionalAxes: [], series: [series])
    }
}

/// Recovery (top) and strain (bottom) as two bar charts on one shared time axis with one
/// shared selection, instead of a dual-axis chart (screen 48).
struct RDRecoveryStrainCharts: View {
    let points: [DailyScorePoint]
    var normalRecovery: ClosedRange<Double>?
    @State private var selection: Date?

    private var selected: DailyScorePoint? {
        guard let selection else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selection)) < abs($1.date.timeIntervalSince(selection)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RDSpacing.sm) {
            if let selected {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selected.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))).font(RDFont.captionBold())
                    HStack(spacing: RDSpacing.md) {
                        Text(selected.recovery.map { "Recovery \($0)%" } ?? "No recovery").font(RDFont.captionBold()).foregroundStyle(RDColor.mind)
                        Text("Strain \(selected.strain.formatted(.number.precision(.fractionLength(1))))").font(RDFont.captionBold()).foregroundStyle(RDColor.primaryText)
                        Text("\(selected.workoutCount) workout\(selected.workoutCount == 1 ? "" : "s")").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    .lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(.horizontal, RDSpacing.md).padding(.vertical, RDSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RDColor.background, in: RoundedRectangle(cornerRadius: 12))
            }
            HStack {
                Text("Recovery %").font(RDFont.captionBold()).foregroundStyle(RDColor.mind)
                Spacer()
                if let normalRecovery {
                    Text("band = your normal \(Int(normalRecovery.lowerBound))–\(Int(normalRecovery.upperBound))").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
            Chart {
                if let normalRecovery, let first = points.first?.date, let last = points.last?.date {
                    RectangleMark(xStart: .value("Start", first), xEnd: .value("End", last), yStart: .value("Low", normalRecovery.lowerBound), yEnd: .value("High", normalRecovery.upperBound))
                        .foregroundStyle(RDColor.mind.opacity(0.08))
                }
                ForEach(points) { point in
                    if let recovery = point.recovery {
                        BarMark(x: .value("Day", point.date, unit: .day), y: .value("Recovery", recovery))
                            .foregroundStyle(point.date == selected?.date ? RDColor.mind : RDColor.mind.opacity(0.45))
                    }
                }
                if let selected { RuleMark(x: .value("Selected", selected.date, unit: .day)).foregroundStyle(RDColor.ink.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3])) }
            }
            .chartYScale(domain: 0...100)
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(position: .trailing, values: [0, 50, 100]) }
            .chartXSelection(value: $selection)
            .frame(height: 110)
            .accessibilityLabel("Recovery per day")

            Text("Strain (0–21)").font(RDFont.captionBold()).foregroundStyle(RDColor.primaryText)
            Chart {
                ForEach(points) { point in
                    BarMark(x: .value("Day", point.date, unit: .day), y: .value("Strain", point.strain))
                        .foregroundStyle(point.date == selected?.date ? RDColor.primaryText : RDColor.primaryText.opacity(0.4))
                }
                if let selected { RuleMark(x: .value("Selected", selected.date, unit: .day)).foregroundStyle(RDColor.ink.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3])) }
            }
            .chartYScale(domain: 0...21)
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .chartYAxis { AxisMarks(position: .trailing, values: [0, 10, 20]) }
            .chartXSelection(value: $selection)
            .frame(height: 80)
            .accessibilityLabel("Strain per day")
        }
    }
}

/// A tappable card that opens a deeper insight screen (Strength progress, Performance,
/// Training load, Sleep, Report). Wrap it in a NavigationLink with `.buttonStyle(.plain)`.
struct RDInsightLinkCard: View {
    let title: String
    let subtitle: String
    var systemImage: String?

    var body: some View {
        RDCard {
            HStack(spacing: RDSpacing.md) {
                if let systemImage {
                    Image(systemName: systemImage).foregroundStyle(RDColor.primaryText).frame(width: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text(subtitle).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(RDColor.muted)
            }
        }
    }
}

/// "See more ›" line at the bottom of a tappable card, so it reads as a link.
struct RDDetailHint: View {
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Text(text).font(RDFont.captionBold()).foregroundStyle(RDColor.primaryText).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(RDFont.sized(11, .semibold)).foregroundStyle(RDColor.primaryText)
        }
    }
}
