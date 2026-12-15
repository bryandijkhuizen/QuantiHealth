import Charts
import SwiftUI

/// Health > Trends (docs/design/screens/Trends.dc.html). HRV and resting-heart-rate history
/// are a small, deliberate backend extension (HealthKitService.hrvHistory/restingHeartHistory,
/// same pattern as the existing weightHistory) — Fase 6 reported this needed extension rather
/// than fabricating sparkline data. Respiratory rate, oxygen saturation and wrist/body
/// temperature have no history query anywhere in the app yet, so (like the old BiomarkersView)
/// they show today's latest value only, not a sparkline.
struct RDTrendsScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var rangeDays = 30

    private var cutoff: Date { Calendar.current.date(byAdding: .day, value: -rangeDays, to: .now) ?? .distantPast }
    private var previousCutoff: Date { Calendar.current.date(byAdding: .day, value: -rangeDays * 2, to: .now) ?? .distantPast }

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                RDSegmentedControl(options: [(value: 7, title: "7 days"), (value: 30, title: "30 days"), (value: 90, title: "90 days")], selection: $rangeDays)

                HStack {
                    RDSectionHeader(title: "Heart")
                    Spacer()
                    NavigationLink(value: RDHealthRoute.heart(.overview)) {
                        Text("All heart data").font(RDFont.caption()).foregroundStyle(RDColor.primary)
                    }
                }
                HStack(spacing: RDSpacing.md) {
                    NavigationLink(value: RDHealthRoute.heart(.trend(metric: .hrv, period: .week, selected: nil))) {
                        biomarkerTile(title: "HRV", unit: "ms", history: model.hrvHistory, goodDirection: .higherIsBetter)
                    }
                    .buttonStyle(.plain)
                    NavigationLink(value: RDHealthRoute.heart(.trend(metric: .restingHeartRate, period: .week, selected: nil))) {
                        biomarkerTile(title: "Resting heart rate", unit: "bpm", history: model.restingHeartHistory, goodDirection: .lowerIsBetter)
                    }
                    .buttonStyle(.plain)
                }

                RDSectionHeader(title: "Breathing & temperature")
                RDListCard {
                    snapshotRow("Respiratory rate", value: model.summary.respiratoryRate, unit: "br/min", note: "Latest")
                    RDRowDivider()
                    snapshotRow("Oxygen saturation", value: model.summary.oxygenSaturation, unit: "%", note: "Latest")
                    RDRowDivider()
                    snapshotRow("Wrist temperature", value: model.summary.wristTemperatureC, unit: "°C", note: "Last night")
                }

                RDSectionHeader(title: "Body")
                bodyCard
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 110)
            .rdReportScrollOffset()
        }
        .coordinateSpace(name: "rdScroll")
        .background(RDColor.background)
        .task {
            await model.loadWeightHistory()
            await model.loadTrendsHistory()
        }
    }

    private func biomarkerTile(title: String, unit: String, history: [BiomarkerSample], goodDirection: BiomarkerGoodDirection) -> some View {
        let averaged = history.dailyAveraged()
        let points = averaged.filter { $0.date >= cutoff }
        let previousAverage = average(averaged.filter { $0.date >= previousCutoff && $0.date < cutoff })
        let currentAverage = average(points)
        return RDCard {
            Text(title).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            if let latest = points.last {
                Text(latest.value.formatted(.number.precision(.fractionLength(0...1))) + " " + unit).font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
            } else {
                Text("No data").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
            }
            if points.count > 1 {
                Chart(points) { LineMark(x: .value("Date", $0.date), y: .value(title, $0.value)) }
                    .chartXAxis(.hidden).chartYAxis(.hidden)
                    .foregroundStyle(RDColor.health)
                    .frame(height: 36)
            }
            if let previousAverage, let currentAverage, previousAverage > 0 {
                let change = currentAverage - previousAverage
                let isImprovement = goodDirection.isImprovement(change: change)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(change >= 0 ? "↑" : "↓") \(abs(change).formatted(.number.precision(.fractionLength(0...1)))) \(unit)")
                        .font(RDFont.captionBold()).foregroundStyle(isImprovement ? RDColor.success : RDColor.destructive)
                    Text("vs previous period").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
        }
    }

    private func average(_ samples: [BiomarkerSample]) -> Double? {
        samples.isEmpty ? nil : samples.map(\.value).reduce(0, +) / Double(samples.count)
    }

    private func snapshotRow(_ name: String, value: Double, unit: String, note: String) -> some View {
        HStack {
            Text(name).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            Spacer()
            if value > 0 {
                Text(note).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                Text(value.formatted(.number.precision(.fractionLength(1))) + " " + unit).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            } else {
                Text("No data").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
        .padding(.horizontal, RDSpacing.lg)
        .frame(minHeight: 50)
    }

    private var weightPoints: [WeightChartMath.ChartPoint] {
        let filtered = model.weightHistory.filter { $0.date >= cutoff }
        return WeightChartMath.chartPoints(from: filtered, aggregatesByWeek: rangeDays > 30)
    }

    private var bodyCard: some View {
        RDCard {
            HStack {
                VStack(alignment: .leading) {
                    Text("Weight").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    Text(model.summary.bodyMassKg > 0 ? model.summary.bodyMassKg.formatted(.number.precision(.fractionLength(1))) + " kg" : "No data").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text("Body fat").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    Text(model.summary.bodyFatPercent > 0 ? model.summary.bodyFatPercent.formatted(.number.precision(.fractionLength(1))) + " %" : "No data").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                }
            }
            if weightPoints.count > 1 {
                Chart(weightPoints) {
                    LineMark(x: .value("Date", $0.date), y: .value("Weight", $0.kg))
                    AreaMark(x: .value("Date", $0.date), y: .value("Weight", $0.kg)).opacity(0.08)
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: WeightChartMath.yAxisDomain(for: weightPoints))
                .foregroundStyle(RDColor.primary)
                .frame(height: 56)
                HStack {
                    Text(weightPoints.first?.date.formatted(.dateTime.day().month(.abbreviated)) ?? "")
                    Spacer()
                    if model.summary.heightCm > 0 { Text("Height \(Int(model.summary.heightCm)) cm") }
                    Spacer()
                    Text(weightPoints.last?.date.formatted(.dateTime.day().month(.abbreviated)) ?? "")
                }
                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            } else if model.summary.heightCm > 0 {
                Text("Height \(Int(model.summary.heightCm)) cm").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
    }
}
