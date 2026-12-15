import Charts
import HealthKit
import SwiftUI

/// Heart overview (docs/design/heart/screens/HeartHome.dc.html, screen 42) — the landing
/// screen for every "All heart data"/"Open heart" entry point elsewhere in the app.
///
/// Deliberate simplifications (see the Heart details report): the zone card and "Sleeping
/// average" tile always reflect the trailing 7 days / last night respectively, regardless of
/// the selected D/W/M/6M/Y period — computing true zone-minutes or a sleeping average over a
/// 6-month or 1-year range would mean loading raw samples for that whole range, which is
/// exactly what the aggregate-based tiles elsewhere on this screen are built to avoid.
struct RDHeartHomeScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var period: HeartPeriod = HeartFilterStore.shared.period == .hour ? .day : HeartFilterStore.shared.period

    @State private var periodAggregates: [HeartAggregate] = []
    @State private var tileAverages: [HeartMetric: Double] = [:]
    @State private var recentSamples: [HeartSample] = []
    @State private var eventCount: Int = 0

    private let calendar = Calendar.current

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                periodStrip
                heartRateCard
                tilesGrid
                zoneCard
                notificationsRow
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle("Heart")
        .navigationBarTitleDisplayMode(.large)
        .task(id: period) { await load() }
        .onChange(of: period) { _, newValue in HeartFilterStore.shared.period = newValue }
    }

    // MARK: - Period strip

    private var periodStrip: some View {
        HStack(spacing: 3) {
            ForEach(HeartPeriod.dayScreenCases, id: \.self) { p in
                Button { period = p } label: {
                    Text(p.rawValue)
                        .font(RDFont.bodyBold())
                        .frame(maxWidth: .infinity).frame(height: 34)
                        .foregroundStyle(RDColor.ink)
                        .background(period == p ? RDColor.surface : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .shadow(color: .black.opacity(period == p ? 0.12 : 0), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RDColor.background)
        .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
    }

    // MARK: - Heart rate card

    private var rangeText: String {
        let values = periodAggregates.flatMap { [$0.min, $0.max] }.compactMap { $0 }
        guard let lo = values.min(), let hi = values.max() else { return "–" }
        return "\(Int(lo))–\(Int(hi))"
    }

    private var sideLabelAndValue: (label: String, value: String) {
        if period == .day {
            if let latest = recentSamples.filter({ calendar.isDateInToday($0.date) }).max(by: { $0.date < $1.date }) {
                return ("Latest · " + latest.date.formatted(date: .omitted, time: .shortened), "\(Int(latest.bpm))")
            }
            return ("Latest", "–")
        }
        let resting = tileAverages[.restingHeartRate]
        return ("Avg resting", resting.map { "\(Int($0))" } ?? "–")
    }

    private var heartRateCard: some View {
        NavigationLink(value: destinationForHeartRateCard) {
            RDCard {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Heart rate · " + periodNoun).font(RDFont.captionBold()).foregroundStyle(RDColor.mutedAlt)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(rangeText).font(.system(size: 30, weight: .heavy))
                            Text("bpm").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(sideLabelAndValue.label).font(RDFont.captionBold()).foregroundStyle(RDColor.mutedAlt)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(sideLabelAndValue.value).font(.system(size: 20, weight: .heavy)).foregroundStyle(RDColor.health)
                            Text("bpm").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                        }
                    }
                }
                miniChart
                HStack {
                    Spacer()
                    Text(ctaLabel).font(RDFont.captionBold()).foregroundStyle(RDColor.primary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var destinationForHeartRateCard: RDHealthRoute {
        period == .day ? .heart(.day(.now)) : .heart(.trend(metric: .heartRate, period: period, selected: nil))
    }

    private var periodNoun: String {
        switch period {
        case .day: return "today"
        case .week: return "this week"
        case .month: return "last 30 days"
        case .sixMonth: return "last 6 months"
        case .year: return "this year"
        case .hour: return "this hour"
        }
    }

    private var ctaLabel: String {
        switch period {
        case .day: return "See the day"
        case .week: return "See the week"
        case .month: return "See the month"
        case .sixMonth: return "See 6 months"
        case .year: return "See the year"
        case .hour: return "See the hour"
        }
    }

    private var miniChart: some View {
        Chart {
            ForEach(periodAggregates, id: \.start) { bucket in
                if let min = bucket.min, let max = bucket.max {
                    BarMark(x: .value("", bucket.start), yStart: .value("", min), yEnd: .value("", max))
                        .foregroundStyle(RDColor.health)
                        .cornerRadius(2)
                } else {
                    PointMark(x: .value("", bucket.start), y: .value("", 42))
                        .symbolSize(8)
                        .foregroundStyle(RDColor.separator)
                }
            }
        }
        .chartYScale(domain: 40...180)
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { AxisValueLabel() } }
        .chartYAxis(.hidden)
        .frame(height: 72)
    }

    // MARK: - Tiles

    private var tilesGrid: some View {
        let tiles: [HeartMetric] = [.restingHeartRate, .hrv, .walking, .cardioRecovery, .vo2Max, .sleepingAverage]
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: RDSpacing.md), GridItem(.flexible(), spacing: RDSpacing.md)], spacing: RDSpacing.md) {
            ForEach(tiles) { metric in
                NavigationLink(value: RDHealthRoute.heart(.trend(metric: metric == .sleepingAverage ? .restingHeartRate : metric, period: period == .day ? .week : period, selected: nil))) {
                    RDCard {
                        Text(metric.title).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(tileValue(metric)).font(.system(size: 24, weight: .heavy))
                            Text(metric.unit).font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                        }
                        Text(tileSubtitle(metric)).font(RDFont.captionBold()).foregroundStyle(tileSubtitleColor(metric))
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func tileValue(_ metric: HeartMetric) -> String {
        guard let value = tileAverages[metric] else { return "–" }
        return metric == .hrv || metric == .vo2Max ? String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",") : "\(Int(value))"
    }

    private func tileSubtitle(_ metric: HeartMetric) -> String {
        guard tileAverages[metric] != nil else { return "No data" }
        switch metric {
        case .restingHeartRate: return "Avg " + periodNoun
        case .hrv: return "Avg " + periodNoun
        case .walking: return "Avg " + periodNoun
        case .cardioRecovery: return "Avg " + periodNoun
        case .vo2Max: return "Estimated"
        case .sleepingAverage: return "Last night"
        case .heartRate: return ""
        }
    }

    private func tileSubtitleColor(_ metric: HeartMetric) -> Color { RDColor.muted }

    // MARK: - Zones

    private var maxHeartRate: Double { OutdoorActivityMetrics.estimatedMaxHeartRate(birthYear: model.summary.birthYear) }
    private var zoneMinutes: [Int: Double] { HeartAggregation.zoneMinutes(samples: recentSamples, maxHeartRate: maxHeartRate) }
    private var totalZoneMinutes: Double { zoneMinutes.values.reduce(0, +) }

    private var zoneCard: some View {
        RDCard {
            HStack {
                Text("Time in heart rate zones").font(RDFont.headline())
                Spacer()
                Text("Last 7 days").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(1...5, id: \.self) { zone in
                        let fraction = totalZoneMinutes > 0 ? (zoneMinutes[zone] ?? 0) / totalZoneMinutes : 0.2
                        Rectangle().fill(zoneColor(zone)).frame(width: geo.size.width * CGFloat(fraction))
                    }
                }
            }
            .frame(height: 14)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 4) {
                ForEach(1...5, id: \.self) { zone in
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Z\(zone)").font(RDFont.bodyBold())
                        Text(durationLabel(zoneMinutes[zone] ?? 0)).font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
                    }
                }
            }
        }
    }

    private func zoneColor(_ zone: Int) -> Color {
        switch zone {
        case 1: return Color(red: 0.945, green: 0.788, blue: 0.816)
        case 2: return Color(red: 0.890, green: 0.604, blue: 0.651)
        case 3: return RDColor.health
        case 4: return RDColor.healthDark
        default: return Color(red: 0.431, green: 0.086, blue: 0.149)
        }
    }

    private func durationLabel(_ minutes: Double) -> String {
        guard minutes > 0 else { return "0 min" }
        let h = Int(minutes) / 60, m = Int(minutes) % 60
        return h > 0 ? "\(h) h \(String(format: "%02d", m))" : "\(m) min"
    }

    // MARK: - Notifications

    private var notificationsRow: some View {
        NavigationLink(value: RDHealthRoute.heart(.trend(metric: .restingHeartRate, period: .month, selected: nil))) {
            RDCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Heart notifications").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text("High, low and irregular rhythm · 30 days").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    Spacer()
                    Text(eventCount == 0 ? "None" : "\(eventCount)").font(RDFont.body()).foregroundStyle(RDColor.muted)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Load

    private func load() async {
        let (start, end, bucket) = periodWindow(for: period)
        async let agg = HeartMetricsService.shared.aggregates(identifier: .heartRate, unit: HKUnit.count().unitDivided(by: .minute()), start: start, end: end, bucket: bucket, calendar: calendar)
        async let resting = HeartMetricsService.shared.dailyHistory(.restingHeartRate, since: start)
        async let hrv = HeartMetricsService.shared.dailyHistory(.hrv, since: start)
        async let walking = HeartMetricsService.shared.dailyHistory(.walking, since: start)
        async let recovery = HeartMetricsService.shared.dailyHistory(.cardioRecovery, since: start)
        async let vo2 = HeartMetricsService.shared.dailyHistory(.vo2Max, since: start)
        async let sevenDaySamples = HeartMetricsService.shared.classifiedSamples(in: DateInterval(start: calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: .now))!, end: .now), workouts: model.displayWorkouts, calendar: calendar)
        async let events = HeartMetricsService.shared.heartEvents(since: calendar.date(byAdding: .day, value: -30, to: .now) ?? .now)

        let (aggregates, restingHistory, hrvHistory, walkingHistory, recoveryHistory, vo2History, samples, eventList) =
            await (agg, resting, hrv, walking, recovery, vo2, sevenDaySamples, events)

        periodAggregates = aggregates
        recentSamples = samples
        eventCount = eventList.count
        let sleepingAvg = HeartAggregation.stats(of: samples.filter { $0.context == .asleep })?.average

        var averages: [HeartMetric: Double] = [:]
        averages[.restingHeartRate] = mean(restingHistory.map(\.value))
        averages[.hrv] = mean(hrvHistory.map(\.value))
        averages[.walking] = mean(walkingHistory.map(\.value))
        averages[.cardioRecovery] = mean(recoveryHistory.map(\.value))
        averages[.vo2Max] = vo2History.last?.value
        averages[.sleepingAverage] = sleepingAvg
        tileAverages = averages
    }

    private func mean(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    private func periodWindow(for period: HeartPeriod) -> (start: Date, end: Date, bucket: DateComponents) {
        let end = Date.now
        var hourBucket = DateComponents(); hourBucket.hour = 1
        var dayBucket = DateComponents(); dayBucket.day = 1
        var weekBucket = DateComponents(); weekBucket.weekOfYear = 1
        var monthBucket = DateComponents(); monthBucket.month = 1
        switch period {
        case .hour, .day:
            return (calendar.startOfDay(for: end), calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)) ?? end, hourBucket)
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
