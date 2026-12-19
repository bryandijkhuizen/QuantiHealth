import Charts
import HealthKit
import SwiftUI

/// Heart trends (docs/design/heart/screens/HeartTrend.dc.html, screen 45) — the one Heart
/// screen whose period switch happens in place rather than by navigating away, since this is
/// where W/M/6M/Y actually render (§6 of the brief).
///
/// Deliberate simplification: the chart/stats here are always built from the full
/// (unfiltered) `HKStatisticsCollectionQuery` aggregates — applying HeartFilterState's
/// context/time-of-day/source filters here would mean loading raw per-day samples for the
/// whole displayed range, which for 6M/Y is exactly what `HeartMetricsService.aggregates`
/// is built to avoid (§9: "Niet alle samples van een jaar laden"). The Filters entry point
/// and its removable chips are still fully present (reading/writing the same shared
/// `HeartFilterStore` as HeartDay/HeartHour, where filtering a week of raw samples is cheap
/// and does take full effect), just not wired to filter this screen's own aggregate bars.
struct RDHeartTrendScreen: View {
    @EnvironmentObject private var model: AppModel
    @State var metric: HeartMetric
    @State var period: HeartPeriod
    @State var selected: Date?

    @State private var selection: Date?
    @State private var aggregates: [HeartAggregate] = []
    @State private var previousAggregates: [HeartAggregate] = []
    @State private var compare = true
    @State private var filter = HeartFilterStore.shared.filter
    @State private var showFilterSheet = false

    private let calendar = Calendar.current

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                metricChips
                filtersRow
                periodStrip
                chartCard
                statTiles
                explanationCard
                openDayRow
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle(metric.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(metric.rawValue)-\(period.rawValue)") { await load() }
        .sheet(isPresented: $showFilterSheet, onDismiss: { filter = HeartFilterStore.shared.filter }) { RDHeartFilterScreen() }
    }

    // MARK: - Metric chips

    private var metricChips: some View {
        HStack(spacing: 6) {
            ForEach(HeartMetric.trendChips) { chipMetric in
                Button { metric = chipMetric; selection = nil } label: {
                    Text(chipMetric.chipLabel)
                        .font(RDFont.captionBold())
                        .padding(.horizontal, 12).frame(height: 34)
                        .foregroundStyle(metric == chipMetric ? .white : RDColor.ink)
                        .background(metric == chipMetric ? RDColor.ink : RDColor.surface)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var filtersRow: some View {
        HStack(spacing: 6) {
            Button { showFilterSheet = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease")
                    Text("Filters · \(filter.activeCount)")
                }
                .font(RDFont.captionBold())
                .padding(.horizontal, 12).frame(height: 32)
                .foregroundStyle(RDColor.ink)
                .background(RDColor.surface, in: Capsule())
            }
            .buttonStyle(.plain)
            ForEach(filter.activeChips, id: \.key) { chip in
                Button {
                    filter.remove(chip.key)
                    HeartFilterStore.shared.filter = filter
                } label: {
                    HStack(spacing: 6) {
                        Text(chip.label)
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                    }
                    .font(RDFont.captionBold())
                    .padding(.horizontal, 12).frame(height: 32)
                    .foregroundStyle(RDColor.healthDark)
                    .background(RDColor.healthTint, in: Capsule())
                    .overlay(Capsule().strokeBorder(RDColor.healthDark.opacity(0.35)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var periodStrip: some View {
        HStack(spacing: 3) {
            NavigationLink(value: RDHealthRoute.heart(.day(selected ?? .now))) { pill(title: "D", isCurrent: false) }
            ForEach(HeartPeriod.trendScreenCases, id: \.self) { p in
                Button { period = p; selection = nil } label: { pill(title: p.rawValue, isCurrent: p == period) }
                    .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RDColor.background)
        .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
    }

    private func pill(title: String, isCurrent: Bool) -> some View {
        Text(title)
            .font(RDFont.bodyBold())
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .foregroundStyle(isCurrent ? RDColor.ink : RDColor.muted)
            .background(isCurrent ? RDColor.surface : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .shadow(color: .black.opacity(isCurrent ? 0.12 : 0), radius: 3, y: 1)
    }

    // MARK: - Chart

    private var isRangeMetric: Bool { metric == .heartRate }

    private var yDomain: ClosedRange<Double> {
        let values = aggregates.flatMap { [$0.min, $0.max, $0.average] }.compactMap { $0 }
        guard let lo = values.min(), let hi = values.max(), lo < hi else { return 40...180 }
        let pad = max(2, (hi - lo) * 0.12)
        return (lo - pad)...(hi + pad)
    }

    /// HRV and resting heart rate use the personal 60-day baseline (BaselineEngine), so the
    /// band no longer moves with whatever period happens to be on screen. Other metrics have
    /// no baseline history yet and keep the P10–P90 of the visible buckets.
    private var normalRange: ClosedRange<Double>? {
        guard !isRangeMetric else { return nil }
        let baseline: NormalRange?
        switch metric {
        case .hrv: baseline = BaselineEngine.normalRange(model.baselineHistory.hrv, before: .now, logScale: true)
        case .restingHeartRate: baseline = BaselineEngine.normalRange(model.baselineHistory.restingHeartRate, before: .now)
        default: baseline = nil
        }
        if let baseline { return baseline.lower...baseline.upper }
        return HeartAggregation.normalRange(aggregates.compactMap(\.average))
    }

    private var chartCard: some View {
        RDCard {
            headerBlock
            Chart {
                if let normalRange {
                    RectangleMark(xStart: .value("", aggregates.first?.start ?? .now), xEnd: .value("", aggregates.last?.end ?? .now), yStart: .value("", normalRange.lowerBound), yEnd: .value("", normalRange.upperBound))
                        .foregroundStyle(RDColor.healthTint.opacity(0.7))
                }
                ForEach(aggregates, id: \.start) { bucket in
                    if isRangeMetric {
                        if let min = bucket.min, let max = bucket.max {
                            BarMark(x: .value("Period", bucket.start), yStart: .value("Min", min), yEnd: .value("Max", max))
                                .foregroundStyle(isSelected(bucket) ? RDColor.healthDark : RDColor.health)
                                .cornerRadius(3)
                        }
                    } else if let avg = bucket.average {
                        LineMark(x: .value("Period", bucket.start), y: .value("Value", avg))
                            .foregroundStyle(RDColor.health)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                        PointMark(x: .value("Period", bucket.start), y: .value("Value", avg))
                            .symbolSize(isSelected(bucket) ? 70 : 30)
                            .foregroundStyle(isSelected(bucket) ? RDColor.healthDark : RDColor.health)
                    }
                }
                if compare, !isRangeMetric {
                    ForEach(previousAggregates, id: \.start) { bucket in
                        if let avg = bucket.average {
                            LineMark(x: .value("Period", bucket.start), y: .value("Value", avg))
                                .foregroundStyle(RDColor.mutedAlt)
                                .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                        }
                    }
                }
            }
            .chartYScale(domain: yDomain)
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) }
            .frame(height: 200)
            .chartXSelection(value: $selection)
            .sensoryFeedback(.selection, trigger: selection)
            compareRow
            if let normalRange {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(RDColor.healthTint).frame(width: 14, height: 10)
                    Text("Your normal range: \(Int(normalRange.lowerBound))–\(Int(normalRange.upperBound)) \(metric.unit)")
                }
                .font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
            }
        }
    }

    private func isSelected(_ bucket: HeartAggregate) -> Bool {
        guard let selectedBucket else { return false }
        return selectedBucket.start == bucket.start
    }

    private var selectedBucket: HeartAggregate? {
        guard let selection else { return aggregates.last }
        return aggregates.min { abs($0.start.timeIntervalSince(selection)) < abs($1.start.timeIntervalSince(selection)) }
    }

    private var compareRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Compare with previous period").font(RDFont.bodyBold())
                Text(compareNote).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            Spacer()
            Toggle("", isOn: $compare).labelsHidden().tint(RDColor.health).disabled(isRangeMetric)
        }
        .padding(.top, RDSpacing.xs)
    }

    private var compareNote: String {
        guard !isRangeMetric else { return "Available for Resting, HRV and Walking" }
        guard compare else { return "Off" }
        let currentAvg = average(of: aggregates)
        let prevAvg = average(of: previousAggregates)
        guard let currentAvg, let prevAvg else { return "Dashed line" }
        let diff = currentAvg - prevAvg
        return "Dashed line · " + (diff >= 0 ? "↑ " : "↓ ") + String(format: "%.1f", abs(diff)) + " " + metric.unit + " vs previous"
    }

    private func average(of list: [HeartAggregate]) -> Double? {
        let values = list.compactMap(\.average)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    // MARK: - Header + stats

    private var headerBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let bucket = selectedBucket {
                Text(bucketLabel(bucket) + (isRangeMetric ? " · range" : " · average")).font(RDFont.captionBold()).foregroundStyle(RDColor.mutedAlt)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    if isRangeMetric, let min = bucket.min, let max = bucket.max {
                        Text("\(Int(min))–\(Int(max))").font(.system(size: 30, weight: .heavy))
                    } else {
                        Text(bucket.average.map { formatted($0) } ?? "–").font(.system(size: 30, weight: .heavy))
                    }
                    Text(metric.unit).font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                }
                if let avg = average(of: aggregates) {
                    Text(periodRangeLabel + " · average \(formatted(avg)) \(metric.unit) per \(period.bucketNoun)").font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
                }
            } else {
                Text("No data").font(RDFont.captionBold()).foregroundStyle(RDColor.mutedAlt)
            }
        }
        .frame(minHeight: 60, alignment: .topLeading)
    }

    private func bucketLabel(_ bucket: HeartAggregate) -> String {
        switch period {
        case .week, .month: return bucket.start.formatted(date: .abbreviated, time: .omitted)
        case .sixMonth: return "Week of " + bucket.start.formatted(.dateTime.month(.abbreviated).day())
        case .year: return bucket.start.formatted(.dateTime.month(.wide))
        default: return bucket.start.formatted(date: .abbreviated, time: .omitted)
        }
    }

    private var periodRangeLabel: String {
        guard let first = aggregates.first?.start, let last = aggregates.last?.start else { return "" }
        return first.formatted(date: .abbreviated, time: .omitted) + " – " + last.formatted(date: .abbreviated, time: .omitted)
    }

    private func formatted(_ value: Double) -> String {
        metric.unit == "bpm" ? "\(Int(value.rounded()))" : String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }

    private var statTiles: some View {
        let values = aggregates.flatMap { isRangeMetric ? [$0.min, $0.max].compactMap { $0 } : [$0.average].compactMap { $0 } }
        let avg = average(of: aggregates)
        return RDStatGrid(tiles: [
            RDStatTile(value: avg.map(formatted) ?? "–", label: "Average"),
            RDStatTile(value: values.min().map(formatted) ?? "–", label: "Lowest"),
            RDStatTile(value: values.max().map(formatted) ?? "–", label: "Highest"),
        ], columns: 3)
    }

    private var explanationCard: some View {
        RDCard {
            Text("What this shows").font(RDFont.headline())
            Text(metric.explanation).font(RDFont.body()).foregroundStyle(RDColor.mutedAlt)
        }
    }

    private var openDay: Date {
        if let selectedBucket { return selectedBucket.start }
        return selected ?? .now
    }

    private var openDayRow: some View {
        NavigationLink(value: RDHealthRoute.heart(.day(openDay))) {
            RDCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open " + openDay.formatted(date: .abbreviated, time: .omitted)).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text("See this period hour by hour").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(RDColor.muted)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Load

    private func load() async {
        let (start, end, bucket) = periodWindow(for: period, anchor: selected ?? .now)
        async let current = fetchAggregates(start: start, end: end, bucket: bucket)
        let shift = end.timeIntervalSince(start)
        async let previous = fetchAggregates(start: start.addingTimeInterval(-shift), end: start, bucket: bucket)
        (aggregates, previousAggregates) = await (current, previous)
    }

    private func fetchAggregates(start: Date, end: Date, bucket: DateComponents) async -> [HeartAggregate] {
        switch metric {
        case .heartRate:
            return await HeartMetricsService.shared.aggregates(identifier: .heartRate, unit: HKUnit.count().unitDivided(by: .minute()), start: start, end: end, bucket: bucket, calendar: calendar)
        case .restingHeartRate, .walking, .cardioRecovery:
            let identifier: HKQuantityTypeIdentifier = metric == .restingHeartRate ? .restingHeartRate : (metric == .walking ? .walkingHeartRateAverage : .heartRateRecoveryOneMinute)
            let daily = await HeartMetricsService.shared.aggregates(identifier: identifier, unit: HKUnit.count().unitDivided(by: .minute()), start: start, end: end, bucket: dailyBucket, calendar: calendar)
            return regrouped(daily, bucket: bucket)
        case .hrv:
            let daily = await HeartMetricsService.shared.aggregates(identifier: .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), start: start, end: end, bucket: dailyBucket, calendar: calendar)
            return regrouped(daily, bucket: bucket)
        case .vo2Max, .sleepingAverage:
            return []
        }
    }

    private var dailyBucket: DateComponents { var c = DateComponents(); c.day = 1; return c }

    /// Resting/HRV/Walking/Cardio-recovery are only ever queried as daily aggregates
    /// (HealthKit's own sampling for these is at most once or twice a day, so a direct
    /// weekly/monthly HKStatisticsCollectionQuery bucket is often empty) — 6M/Y regroup those
    /// daily points into weeks/months here, same averaging `dailyAveraged()` already does
    /// for the existing Trends screen sparklines.
    private func regrouped(_ daily: [HeartAggregate], bucket: DateComponents) -> [HeartAggregate] {
        guard bucket.weekOfYear != nil || bucket.month != nil else { return daily }
        let groupingCalendar = calendar
        let unit: Calendar.Component = bucket.weekOfYear != nil ? .weekOfYear : .month
        let grouped = Dictionary(grouping: daily.filter { $0.average != nil }) { groupingCalendar.dateInterval(of: unit, for: $0.start)?.start ?? $0.start }
        return grouped.map { start, items in
            let avg = items.compactMap(\.average).reduce(0, +) / Double(items.count)
            let end = groupingCalendar.dateInterval(of: unit, for: start)?.end ?? start
            return HeartAggregate(start: start, end: end, min: items.compactMap(\.average).min(), max: items.compactMap(\.average).max(), average: avg)
        }.sorted { $0.start < $1.start }
    }

    private func periodWindow(for period: HeartPeriod, anchor: Date) -> (start: Date, end: Date, bucket: DateComponents) {
        let end = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: anchor) ?? anchor)
        var dayBucket = DateComponents(); dayBucket.day = 1
        var weekBucket = DateComponents(); weekBucket.weekOfYear = 1
        var monthBucket = DateComponents(); monthBucket.month = 1
        switch period {
        case .hour, .day:
            return (calendar.date(byAdding: .day, value: -1, to: end) ?? end, end, dayBucket)
        case .week:
            return (calendar.date(byAdding: .day, value: -7, to: end) ?? end, end, dayBucket)
        case .month:
            return (calendar.date(byAdding: .day, value: -30, to: end) ?? end, end, dayBucket)
        case .sixMonth:
            return (calendar.date(byAdding: .month, value: -6, to: end) ?? end, end, weekBucket)
        case .year:
            return (calendar.date(byAdding: .year, value: -1, to: end) ?? end, end, monthBucket)
        }
    }
}
