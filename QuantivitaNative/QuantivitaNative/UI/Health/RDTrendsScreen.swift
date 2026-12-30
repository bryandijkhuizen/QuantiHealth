import Charts
import SwiftUI

/// Health > Trends (docs/design/insights/screens/TrendsV2.dc.html, screen 49). Every tile
/// shows its metric against the personal normal range from BaselineEngine, with the
/// previous period as a dashed line. A chip only turns green or orange when the change is
/// bigger than the metric's normal day-to-day variation.
struct RDTrendsScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var rangeDays = 30

    private struct Tile: Identifiable {
        let title: String
        let unit: String
        let valueText: String
        let insight: MetricInsight
        let previous: [BiomarkerSample]
        let change: Double?
        let goodDirection: BiomarkerGoodDirection
        let fractionDigits: Int
        let color: Color
        let route: RDHealthRoute?
        var id: String { title }
    }

    private func tile(_ title: String, unit: String, series: [BiomarkerSample], latest: Double, logScale: Bool = false, goodDirection: BiomarkerGoodDirection, fractionDigits: Int = 0, color: Color, route: RDHealthRoute? = nil, format: ((Double) -> String)? = nil) -> Tile {
        let insight = MetricInsight.make(series, days: rangeDays, latest: latest, logScale: logScale)
        let previous = MetricInsight.previousPeriod(series, days: rangeDays)
        let change = BaselineEngine.significantChange(current: insight.daily.map(\.value), previous: previous.values, range: insight.range)
        let valueText = insight.latest.map { format?($0) ?? $0.formatted(.number.precision(.fractionLength(fractionDigits))) } ?? "No data"
        return Tile(title: title, unit: unit, valueText: valueText, insight: insight, previous: previous.shifted, change: change, goodDirection: goodDirection, fractionDigits: fractionDigits, color: color, route: route)
    }

    private var tiles: [Tile] {
        let history = model.baselineHistory
        let wristCenter = MetricInsight.make(history.wristTemperature, days: 1).range?.center
        return [
            tile("HRV", unit: "ms", series: history.hrv, latest: model.summary.hrvMs, logScale: true, goodDirection: .higherIsBetter, color: RDColor.health,
                 route: .heart(.trend(metric: .hrv, period: .month, selected: nil))),
            tile("Resting HR", unit: "bpm", series: history.restingHeartRate, latest: model.summary.restingHeartBpm, goodDirection: .lowerIsBetter, color: RDColor.health,
                 route: .heart(.trend(metric: .restingHeartRate, period: .month, selected: nil))),
            tile("Respiratory rate", unit: "/min", series: history.respiratoryRate, latest: model.summary.respiratoryRate, goodDirection: .lowerIsBetter, fractionDigits: 1, color: RDColor.primary, route: .metric(.respiratoryRate)),
            tile("Wrist temperature", unit: "°C", series: history.wristTemperature, latest: model.summary.wristTemperatureC, goodDirection: .lowerIsBetter, fractionDigits: 1, color: RDColor.primary, route: .metric(.wristTemperature)) { value in
                guard let wristCenter else { return value.formatted(.number.precision(.fractionLength(1))) }
                let delta = value - wristCenter
                return (delta >= 0 ? "+" : "−") + abs(delta).formatted(.number.precision(.fractionLength(1)))
            },
            tile("Oxygen saturation", unit: "%", series: history.oxygenSaturation, latest: model.summary.oxygenSaturation, goodDirection: .higherIsBetter, color: RDColor.primary, route: .metric(.oxygenSaturation)),
            tile("Sleep", unit: "", series: history.sleepMinutes, latest: model.summary.sleepMinutes, goodDirection: .higherIsBetter, color: RDColor.primary, route: .sleep) { minutes in
                "\(Int(minutes) / 60)h \(String(format: "%02d", Int(minutes) % 60))"
            },
        ]
    }

    var body: some View {
        let tiles = tiles
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                RDSegmentedControl(options: [(value: 7, title: "7 days"), (value: 30, title: "30 days"), (value: 90, title: "90 days")], selection: $rangeDays)
                changesCard(tiles)
                HStack {
                    legendItem(Capsule().fill(RDColor.health).frame(width: 16, height: 3), "This period")
                    legendItem(Capsule().stroke(RDColor.inactiveBorder, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])).frame(width: 16, height: 2), "Period before")
                    legendItem(Rectangle().fill(RDColor.health.opacity(0.2)).frame(width: 16, height: 8), "Your normal")
                    Spacer()
                    NavigationLink(value: RDHealthRoute.heart(.overview)) {
                        Text("All heart data").font(RDFont.caption()).foregroundStyle(RDColor.primaryText)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: RDSpacing.md), count: 2), spacing: RDSpacing.md) {
                    ForEach(tiles) { tile in
                        if let route = tile.route {
                            NavigationLink(value: route) { tileView(tile) }.buttonStyle(.plain)
                        } else {
                            tileView(tile)
                        }
                    }
                }
                bodyCard
                measurementsCard
                NavigationLink(value: RDHealthRoute.trainingLoad) {
                    RDInsightLinkCard(title: "Training load", subtitle: "Fitness, fatigue and form from your workouts", systemImage: "chart.line.uptrend.xyaxis")
                }
                .buttonStyle(.plain)
                NavigationLink(value: RDHealthRoute.performance) {
                    RDInsightLinkCard(title: "Performance", subtitle: "Fastest times, power curve and efficiency for runs and rides", systemImage: "speedometer")
                }
                .buttonStyle(.plain)
                NavigationLink(value: RDHealthRoute.report) {
                    RDInsightLinkCard(title: "Weekly and monthly report", subtitle: "Compare with the period before and share it", systemImage: "doc.text.magnifyingglass")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 130)
            .rdReportScrollOffset()
        }
        .coordinateSpace(name: "rdScroll")
        .background(RDColor.background)
        .task {
            await model.loadWeightHistory()
            await model.loadBodyMeasurements()
            if model.baselineHistory.isEmpty { await model.loadTrendsHistory() }
        }
    }

    private func legendItem(_ swatch: some View, _ text: String) -> some View {
        HStack(spacing: 5) { swatch; Text(text).font(RDFont.sized(12)).foregroundStyle(RDColor.muted) }
    }

    /// Up to three metrics whose change is bigger than their normal variation.
    private func changesCard(_ tiles: [Tile]) -> some View {
        let changed = tiles.filter { $0.change != nil }.prefix(3)
        return RDCard {
            Text(rangeDays == 7 ? "THIS WEEK" : rangeDays == 30 ? "THIS MONTH" : "LAST 90 DAYS")
                .font(RDFont.captionBold()).tracking(0.5).foregroundStyle(RDColor.health)
            if changed.isEmpty {
                Text("Everything is within your normal range.").font(RDFont.body()).foregroundStyle(RDColor.ink)
            } else {
                ForEach(Array(changed)) { tile in
                    let change = tile.change ?? 0
                    let good = tile.goodDirection.isImprovement(change: change)
                    HStack(alignment: .top, spacing: RDSpacing.sm) {
                        Circle().fill(good ? RDColor.mind : RDColor.warningText).frame(width: 8, height: 8).padding(.top, 6)
                        Text(changeSentence(tile, change: change)).font(RDFont.body()).foregroundStyle(RDColor.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if changed.count < tiles.count {
                    Text("Everything else is within your normal range.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
        }
    }

    private func changeSentence(_ tile: Tile, change: Double) -> AttributedString {
        let amount: String
        if tile.title == "Sleep" { amount = "\(Int(abs(change).rounded())) min" }
        else { amount = "\(abs(change).formatted(.number.precision(.fractionLength(tile.fractionDigits)))) \(tile.unit)" }
        let direction = tile.title == "Sleep" ? (change > 0 ? "longer" : "shorter") : (change > 0 ? "higher" : "lower")
        var lead = AttributedString("\(tile.title) \(amount) \(direction)")
        lead.font = RDFont.sized(15, .bold)
        return lead + AttributedString(" than the period before, more than your normal day-to-day variation.")
    }

    private func tileView(_ tile: Tile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tile.title).font(RDFont.captionBold()).foregroundStyle(RDColor.muted).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(tile.valueText).font(RDFont.sized(24, .heavy)).foregroundStyle(RDColor.ink).lineLimit(1).minimumScaleFactor(0.6)
                if tile.insight.latest != nil, !tile.unit.isEmpty { Text(tile.unit).font(RDFont.captionBold()).foregroundStyle(RDColor.muted) }
            }
            if tile.insight.daily.count > 1 {
                RDBaselineBandChart(title: tile.title, unit: tile.unit, daily: tile.insight.daily, range: tile.insight.range, previous: tile.previous, color: tile.color, compact: true, fractionDigits: tile.fractionDigits)
            } else {
                Text("Not enough data").font(RDFont.caption()).foregroundStyle(RDColor.muted).frame(height: 44)
            }
            if case .calibrating(let collected, let needed) = tile.insight.status {
                RDStatusChip(kind: .calibrating, text: "Baseline \(collected)/\(needed)")
            } else if tile.insight.status != .noData {
                let unit = tile.title == "Sleep" ? "min" : tile.unit
                RDStatusChip(change: tile.change, goodDirection: tile.goodDirection, unit: unit, fractionDigits: tile.title == "Sleep" ? 0 : tile.fractionDigits)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous))
    }

    // MARK: - Weight

    private var cutoff: Date { Calendar.current.date(byAdding: .day, value: -rangeDays, to: .now) ?? .distantPast }

    private var weightSamples: [WeightSample] { model.weightHistory.filter { $0.date >= cutoff } }

    private var weightTrend: [WeightChartMath.ChartPoint] {
        // The trend needs the week before the cutoff too, so its first point isn't a single weigh-in.
        let lookback = Calendar.current.date(byAdding: .day, value: -7, to: cutoff) ?? cutoff
        return WeightChartMath.trend(from: model.weightHistory.filter { $0.date >= lookback }).filter { $0.date >= cutoff }
    }

    private var bodyCard: some View {
        let samples = weightSamples
        let trend = weightTrend
        let dots = samples.map { WeightChartMath.ChartPoint(date: $0.date, kg: $0.kg) }
        return RDCard {
            Text("Weight").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            HStack(spacing: RDSpacing.xl) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Trend").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    Text(trend.last.map { $0.kg.formatted(.number.precision(.fractionLength(1))) + " kg" } ?? (model.summary.bodyMassKg > 0 ? model.summary.bodyMassKg.formatted(.number.precision(.fractionLength(1))) + " kg" : "No data"))
                        .font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                }
                if let rate = WeightChartMath.ratePerWeek(trend) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rate").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                        Text((rate >= 0 ? "+" : "−") + abs(rate).formatted(.number.precision(.fractionLength(2))) + " kg/week").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                    }
                }
                if model.summary.bodyFatPercent > 0 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Body fat").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                        Text(model.summary.bodyFatPercent.formatted(.number.precision(.fractionLength(1))) + " %").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                    }
                }
            }
            if dots.count > 1 {
                Text("Daily weigh-ins swing with water. The 7-day trend line smooths that out.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                Chart {
                    ForEach(dots) { point in
                        PointMark(x: .value("Date", point.date), y: .value("Weight", point.kg))
                            .foregroundStyle(RDColor.primaryText.opacity(0.35)).symbolSize(20)
                    }
                    ForEach(trend) { point in
                        LineMark(x: .value("Date", point.date), y: .value("Trend", point.kg))
                            .foregroundStyle(RDColor.primaryText)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .interpolationMethod(.monotone)
                    }
                }
                .chartYScale(domain: WeightChartMath.yAxisDomain(for: dots))
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
                .frame(height: 120)
                .accessibilityLabel("Weight, trend \(trend.last.map { $0.kg.formatted(.number.precision(.fractionLength(1))) } ?? "unknown") kilograms")
            } else if model.summary.heightCm > 0 {
                Text("Height \(Int(model.summary.heightCm)) cm").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
    }

    /// Body fat and circumferences logged in Progressa; hidden until something was measured.
    @ViewBuilder private var measurementsCard: some View {
        let since = DailyHealthRows.dayKey(cutoff)
        let rows = model.bodyMeasurements?.rows(since: since) ?? []
        if !rows.isEmpty {
            RDCard {
                Text("Measurements").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                Text("Logged in Progressa. Change is over the chosen period.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                ForEach(rows) { row in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title).font(RDFont.captionBold()).foregroundStyle(RDColor.ink)
                            Text(row.date).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        }
                        Spacer()
                        if let change = row.change, abs(change) >= 0.05 {
                            Text((change > 0 ? "+" : "−") + abs(change).formatted(.number.precision(.fractionLength(1))))
                                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        }
                        Text(row.value.formatted(.number.precision(.fractionLength(1))) + " " + row.unit)
                            .font(RDFont.cardTitle()).foregroundStyle(RDColor.ink).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
