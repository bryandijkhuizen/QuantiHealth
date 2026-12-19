import Charts
import SwiftUI

/// Weight history, pushed from You > Health profile. Built fresh (not the old UI's
/// WeightHistoryView, which RDYouScreen's "Weight history" link pointed to by mistake during
/// Fase 6 — caught before the old UI was deleted) but reuses its pure chartPoints/
/// yAxisDomain helpers, same as RDTrendsScreen already does.
struct RDWeightHistoryScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var rangeDays = 30

    private var cutoff: Date { Calendar.current.date(byAdding: .day, value: -rangeDays, to: .now) ?? .distantPast }
    private var filteredSamples: [WeightSample] { model.weightHistory.filter { $0.date >= cutoff } }
    private var chartPoints: [WeightChartMath.ChartPoint] {
        WeightChartMath.chartPoints(from: filteredSamples, aggregatesByWeek: rangeDays > 30)
    }
    private var trendPoints: [WeightChartMath.ChartPoint] {
        let lookback = Calendar.current.date(byAdding: .day, value: -7, to: cutoff) ?? cutoff
        return WeightChartMath.trend(from: model.weightHistory.filter { $0.date >= lookback }).filter { $0.date >= cutoff }
    }
    private var change: Double? {
        guard filteredSamples.count > 1, let first = filteredSamples.first, let last = filteredSamples.last else { return nil }
        return last.kg - first.kg
    }

    private var yDomain: ClosedRange<Double> {
        WeightChartMath.yAxisDomain(for: filteredSamples.map { WeightChartMath.ChartPoint(date: $0.date, kg: $0.kg) })
    }

    private var trendText: String? {
        guard let trend = trendPoints.last else { return nil }
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        var text = "Trend " + trend.kg.formatted(format) + " kg"
        if let rate = WeightChartMath.ratePerWeek(trendPoints) {
            let sign = rate >= 0 ? "+" : "−"
            text += " · " + sign + abs(rate).formatted(.number.precision(.fractionLength(2))) + " kg/week"
        }
        return text
    }

    // Weigh-ins as light dots, 7-day trend as the line (docs/design/insights/PROMPT.md §5).
    private var weightChart: some View {
        Chart {
            ForEach(filteredSamples) { sample in
                PointMark(x: .value("Date", sample.date), y: .value("Weight", sample.kg))
                    .foregroundStyle(RDColor.primary.opacity(0.35))
                    .symbolSize(20)
            }
            ForEach(trendPoints) { point in
                LineMark(x: .value("Date", point.date), y: .value("Trend", point.kg))
                    .foregroundStyle(RDColor.primary)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
        }
        .chartYScale(domain: yDomain)
        .frame(height: 180)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                RDSegmentedControl(options: [(value: 7, title: "7 days"), (value: 30, title: "30 days"), (value: 90, title: "90 days")], selection: $rangeDays)

                RDCard {
                    if filteredSamples.isEmpty {
                        Text("No weight data for this period.").foregroundStyle(RDColor.muted)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(filteredSamples.last?.kg ?? 0, format: .number.precision(.fractionLength(1)))
                                .font(.system(size: 28, weight: .heavy))
                                .foregroundStyle(RDColor.ink)
                            Text("kg").font(RDFont.bodyBold()).foregroundStyle(RDColor.muted)
                        }
                        if let change {
                            Text("\(change >= 0 ? "+" : "")\(change.formatted(.number.precision(.fractionLength(1)))) kg since \(filteredSamples.first?.date.formatted(date: .abbreviated, time: .omitted) ?? "")")
                                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        }
                        if chartPoints.count > 1 {
                            weightChart
                            if let trendText {
                                Text(trendText).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                            }
                        }
                    }
                }

                if !filteredSamples.isEmpty {
                    RDSectionHeader(title: "Entries")
                    RDListCard {
                        ForEach(Array(filteredSamples.reversed().enumerated()), id: \.element.id) { index, sample in
                            if index > 0 { RDRowDivider() }
                            HStack {
                                Text(sample.date.formatted(date: .abbreviated, time: .shortened)).font(RDFont.body()).foregroundStyle(RDColor.ink)
                                Spacer()
                                Text("\(sample.kg.formatted(.number.precision(.fractionLength(1)))) kg").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                            }
                            .padding(.horizontal, RDSpacing.lg).frame(minHeight: 44)
                        }
                    }
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
        }
        .background(RDColor.background)
        .navigationTitle("Weight")
        .navigationBarTitleDisplayMode(.large)
        .task { await model.loadWeightHistory() }
    }
}
