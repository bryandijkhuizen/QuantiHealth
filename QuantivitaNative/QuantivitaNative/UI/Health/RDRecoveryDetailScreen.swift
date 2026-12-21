import SwiftUI

/// Health > Today > Recovery (docs/design/insights/screens/RecoveryDetail.dc.html, screen 48).
/// Recovery and strain per day on one shared time axis, then HRV and resting heart rate as
/// a 7-day average inside their personal normal range (BaselineEngine).
struct RDRecoveryDetailScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var days = 30

    private var points: [DailyScorePoint] { model.scoreHistory(days: days) }
    private var hrv: MetricInsight { MetricInsight.make(model.baselineHistory.hrv, days: days, latest: model.summary.hrvMs, logScale: true) }
    private var rhr: MetricInsight { MetricInsight.make(model.baselineHistory.restingHeartRate, days: days, latest: model.summary.restingHeartBpm) }

    var body: some View {
        let points = points
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                Text(headline).font(RDFont.body()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
                RDSegmentedControl(options: [(value: 7, title: "7D"), (value: 30, title: "30D"), (value: 90, title: "90D")], selection: $days)
                RDCard {
                    Text("Recovery and strain").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                    if let insight = Self.hardDayInsight(points) {
                        Text(insight).font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    if points.contains(where: { $0.recovery != nil }) {
                        RDRecoveryStrainCharts(points: points, normalRecovery: Self.normalRecovery(points))
                    } else {
                        Text("No recovery data in this period yet.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                }
                metricCard(title: "HRV", insight: hrv, unit: "ms", goodDirection: .higherIsBetter, route: .heart(.trend(metric: .hrv, period: .month, selected: nil)))
                metricCard(title: "Resting heart rate", insight: rhr, unit: "bpm", goodDirection: .lowerIsBetter, route: .heart(.trend(metric: .restingHeartRate, period: .month, selected: nil)))
                NavigationLink(value: RDHealthRoute.trainingLoad) {
                    RDInsightLinkCard(title: "Training load", subtitle: "How this week compares with your usual training", systemImage: "chart.line.uptrend.xyaxis")
                }
                .buttonStyle(.plain)
                RDCard {
                    Text("How your normal range works").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text("We compare each day with your previous 60 days. Changes smaller than your usual night-to-night variation count as normal, so one bad night does not turn the day red. Scores get steadier once \(BaselineEngine.readyDays) days are in.")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle("Recovery")
        .navigationBarTitleDisplayMode(.large)
        .task { if model.baselineHistory.isEmpty { await model.loadTrendsHistory() } }
    }

    private var headline: String {
        var parts: [String] = []
        let calibrating = model.recovery.calibrationStatus != .ready
        parts.append("\(model.recovery.score)% today\(calibrating ? ", still learning your baseline." : ".")")
        if let hrvText = Self.trendSentence("HRV", hrv, goodDirection: .higherIsBetter) { parts.append(hrvText) }
        if let rhrText = Self.trendSentence("Resting heart rate", rhr, goodDirection: .lowerIsBetter) { parts.append(rhrText) }
        return parts.joined(separator: " ")
    }

    private func metricCard(title: String, insight: MetricInsight, unit: String, goodDirection: BiomarkerGoodDirection, route: RDHealthRoute) -> some View {
        RDCard {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(RDFont.headline()).foregroundStyle(RDColor.ink)
                Spacer()
                NavigationLink(value: route) { Text("Details").font(RDFont.captionBold()).foregroundStyle(RDColor.primaryText) }
            }
            Text(Self.rangeSentence(insight, unit: unit, goodDirection: goodDirection)).font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
            if insight.daily.count > 1 {
                RDBaselineBandChart(title: title, unit: unit, daily: insight.daily, rolling: insight.rolling, range: insight.range, color: RDColor.health)
                HStack(spacing: RDSpacing.md) {
                    legend(Capsule().fill(RDColor.health).frame(width: 16, height: 3), "7-day average")
                    legend(Circle().fill(RDColor.health.opacity(0.45)).frame(width: 8, height: 8), "Day")
                    if let range = insight.range {
                        legend(Rectangle().fill(RDColor.health.opacity(0.2)).frame(width: 16, height: 8), "Normal \(Int(range.lower.rounded()))–\(Int(range.upper.rounded())) \(unit)")
                    }
                }
            } else {
                Text("No \(title.lowercased()) readings in this period.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
    }

    private func legend(_ swatch: some View, _ text: String) -> some View {
        HStack(spacing: 6) { swatch; Text(text).font(RDFont.sized(12)).foregroundStyle(RDColor.muted) }
    }

    // MARK: - Sentences

    static func rangeSentence(_ insight: MetricInsight, unit: String, goodDirection: BiomarkerGoodDirection) -> String {
        guard let average = insight.rolling.last?.value ?? insight.latest else { return "No readings yet." }
        let value = "\(Int(average.rounded())) \(unit)"
        switch insight.status {
        case .calibrating(let collected, let needed):
            return "Your 7-day average is \(value). Your normal range appears after \(BaselineEngine.minimumDays) days (\(collected)/\(needed))."
        case .noData:
            return "No readings yet."
        default:
            guard let range = insight.range else { return "Your 7-day average is \(value)." }
            let bounds = "\(Int(range.lower.rounded()))–\(Int(range.upper.rounded())) \(unit)"
            if range.contains(average) { return "Your 7-day average is \(value), inside your normal range of \(bounds)." }
            let good = goodDirection.isImprovement(change: average - range.center)
            return "Your 7-day average is \(value), \(average > range.upper ? "above" : "below") your normal range of \(bounds)\(good ? ". A good sign." : ". Worth keeping an eye on.")"
        }
    }

    static func trendSentence(_ name: String, _ insight: MetricInsight, goodDirection: BiomarkerGoodDirection) -> String? {
        guard let first = insight.rolling.first?.value, let last = insight.rolling.last?.value, let range = insight.range else { return nil }
        let change = last - first
        guard abs(change) > range.smallestWorthwhileChange * 2 else { return "\(name) steady." }
        return "\(name) trending \(change > 0 ? "up" : "down")\(goodDirection.isImprovement(change: change) ? ", a good sign." : ".")"
    }

    /// "The 3 days after your hardest day averaged 51%." nil with too little data.
    static func hardDayInsight(_ points: [DailyScorePoint]) -> String? {
        guard let hardest = points.dropLast(3).max(by: { $0.strain < $1.strain }), hardest.strain >= 8,
              let index = points.firstIndex(of: hardest) else { return nil }
        let after = points[(index + 1)...].prefix(3).compactMap(\.recovery)
        let overall = points.compactMap(\.recovery)
        guard after.count >= 2, overall.count >= 7 else { return nil }
        let afterAverage = after.reduce(0, +) / after.count
        let overallAverage = overall.reduce(0, +) / overall.count
        let date = hardest.date.formatted(.dateTime.day().month(.abbreviated))
        return "The days after your hardest day (\(date), strain \(hardest.strain.formatted(.number.precision(.fractionLength(1))))) averaged \(afterAverage)% recovery, against \(overallAverage)% overall."
    }

    static func normalRecovery(_ points: [DailyScorePoint]) -> ClosedRange<Double>? {
        let values = points.compactMap(\.recovery).map(Double.init).sorted()
        guard values.count >= 7 else { return nil }
        return ScoringMath.percentile(values, 0.25)...ScoringMath.percentile(values, 0.75)
    }
}
