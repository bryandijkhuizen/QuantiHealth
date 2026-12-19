import Charts
import SwiftUI

/// Shared detail for metrics without a screen of their own (respiratory rate, wrist
/// temperature, blood oxygen, steps, active energy, food and water). Vitals show their
/// personal normal range; daily totals show bars with the period average.
struct RDMetricDetailScreen: View {
    @EnvironmentObject private var model: AppModel
    let metric: HealthMetric

    @State private var days = 30
    @State private var samples: [BiomarkerSample] = []
    @State private var selection: Date?

    private var visible: [BiomarkerSample] {
        let start = Calendar.current.date(byAdding: .day, value: -(days - 1), to: Calendar.current.startOfDay(for: .now)) ?? .distantPast
        return samples.filter { $0.date >= start }.sorted { $0.date < $1.date }
    }

    private func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(metric.fractionDigits)))
    }

    var body: some View {
        let visible = visible
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                RDSegmentedControl(options: [(value: 7, title: "7D"), (value: 30, title: "30D"), (value: 90, title: "90D")], selection: $days)
                RDCard {
                    headline(visible)
                    if visible.count > 1 {
                        if metric.isDailyTotal { totalsChart(visible) } else { vitalChart }
                    } else {
                        Text("No \(metric.title.lowercased()) data in this period yet.")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                }
                if let stats = MetricPeriodStats.make(visible) {
                    RDCard {
                        HStack(spacing: RDSpacing.md) {
                            statCell("Average", format(stats.average))
                            statCell("Lowest", format(stats.minimum))
                            statCell("Highest", format(stats.maximum))
                        }
                        Text("\(stats.days) day\(stats.days == 1 ? "" : "s") with data, in \(metric.unit).")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                }
                RDCard {
                    Text("About \(metric.title.lowercased())").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text(metric.explanation).font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle(metric.title)
        .navigationBarTitleDisplayMode(.large)
        .task(id: days) {
            if !metric.isDailyTotal, model.baselineHistory.isEmpty { await model.loadTrendsHistory() }
            samples = await model.metricHistory(metric, days: max(days, 90))
        }
    }

    @ViewBuilder
    private func headline(_ visible: [BiomarkerSample]) -> some View {
        let latest = visible.last
        VStack(alignment: .leading, spacing: 2) {
            Text(latest.map { Calendar.current.isDateInToday($0.date) ? "TODAY" : $0.date.formatted(date: .abbreviated, time: .omitted).uppercased() } ?? "LATEST")
                .font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(latest.map { format($0.value) } ?? "—")
                    .font(.system(size: 30, weight: .heavy)).foregroundStyle(RDColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(metric.unit).font(RDFont.bodyBold()).foregroundStyle(RDColor.muted)
            }
            if !metric.isDailyTotal {
                let insight = MetricInsight.make(samples, days: days, logScale: false, allowsNegative: metric == .wristTemperature)
                Text(RDHealthTodayScreen.statusText(insight, unit: metric.unit, goodDirection: metric.goodDirection))
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
    }

    private var vitalChart: some View {
        let insight = MetricInsight.make(samples, days: days, allowsNegative: metric == .wristTemperature)
        return RDBaselineBandChart(
            title: metric.title, unit: metric.unit, daily: insight.daily, rolling: insight.rolling,
            range: insight.range, color: RDColor.primary, fractionDigits: metric.fractionDigits
        )
    }

    private func totalsChart(_ visible: [BiomarkerSample]) -> some View {
        let average = visible.map(\.value).reduce(0, +) / Double(max(visible.count, 1))
        let selected = selection.flatMap { date in visible.first { Calendar.current.isDate($0.date, inSameDayAs: date) } }
        return VStack(alignment: .leading, spacing: RDSpacing.sm) {
            Text(selected.map { "\($0.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) · \(format($0.value)) \(metric.unit)" } ?? "Dashed line is your average for this period.")
                .font(selected == nil ? RDFont.caption() : RDFont.captionBold())
                .foregroundStyle(selected == nil ? RDColor.muted : RDColor.ink)
            Chart {
                ForEach(visible) { sample in
                    BarMark(x: .value("Day", sample.date, unit: .day), y: .value(metric.title, sample.value))
                        .foregroundStyle(selected == nil || selected?.date == sample.date ? RDColor.primary : RDColor.primary.opacity(0.35))
                }
                RuleMark(y: .value("Average", average))
                    .foregroundStyle(RDColor.muted)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            .chartXSelection(value: $selection)
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
            .frame(height: 170)
        }
    }

    private func statCell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            Text(value).font(RDFont.headline()).foregroundStyle(RDColor.ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
