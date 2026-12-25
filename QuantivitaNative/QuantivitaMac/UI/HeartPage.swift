import Charts
import SwiftUI

/// Resting heart rate and heart rate variability over time, and the time spent in each zone.
struct HeartPage: View {
    @Environment(AppState.self) private var state
    @Environment(\.pageWidth) private var pageWidth
    var sample: Dashboard

    var body: some View {
        let data = sample.data, p = Period.make(state.periodKey, data: data)
        let series = HeartStats.series(sample.heartDays, period: p)
        let workouts = data.log.filter { $0.day >= p.start && $0.day <= p.end }
        Page(title: "Heart") {
            if series.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No heart data yet").font(QVFont.head(20)).foregroundStyle(QV.ink)
                    Text("Resting heart rate and heart rate variability come from your Apple Watch, through Quantivita on your iPhone.")
                        .font(QVFont.text()).foregroundStyle(QV.muted).frame(maxWidth: 620, alignment: .leading)
                }
                .card()
            } else {
                KPIRow(items: series.flatMap { one -> [KPIRow.Item] in
                    [.init(label: "\(one.title), latest", value: one.latest.map { Fmt.num($0.value) } ?? "No data", unit: one.unit,
                           delta: Delta(direction: nil, text: one.latest.map { data.fmt.date($0.day) } ?? "")),
                     .init(label: "\(one.title), average", value: one.average.map { Fmt.num($0) } ?? "No data", unit: one.unit,
                           delta: state.compare ? HeartStats.change(one, previousLabel: p.previousLabel) : nil)]
                })
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: QV.gap, alignment: .top), count: pageWidth < 900 ? 1 : 2), spacing: QV.gap) {
                    ForEach(series) { chartCard($0, data.fmt, p) }
                }
                if !workouts.isEmpty { ZonesCard(workouts: workouts, zones: sample.zones, word: "workout") }
                PageNote(text: "Measured by your Apple Watch, one value per day. The band shows where most of your earlier days fell.")
            }
        }
    }

    private func chartCard(_ one: HeartStats.Series, _ fmt: Fmt, _ p: Period) -> some View {
        let normalText = one.normal.map { "Normal \(Fmt.num($0.lowerBound))–\(Fmt.num($0.upperBound)) \(one.unit)" }
            ?? "Normal range after \(NormalRange.minimumDays) days of data"
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: one.title) { LegendText(text: normalText) }
            if one.points.isEmpty {
                Text("Not measured in this period.").font(QVFont.text()).foregroundStyle(QV.muted)
            } else {
                chart(one, fmt, p).frame(height: 200)
            }
        }
        .card()
        .id(one.id)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(one.title), average \(one.average.map { Fmt.num($0) } ?? "unknown") \(one.unit) in this period. \(normalText)")
    }

    /// Straight lines between days, open where days are missing, one y-axis that fits the values.
    private func chart(_ one: HeartStats.Series, _ fmt: Fmt, _ p: Period) -> some View {
        let values = one.points.map(\.value) + [one.normal?.lowerBound, one.normal?.upperBound].compactMap { $0 }
        let low = values.min() ?? 0, high = values.max() ?? 1
        let pad = max((high - low) * 0.15, 1)
        let start = p.key == .all ? (one.points.first?.day ?? p.start) : p.start
        let color = one.isHeartRate ? QV.heart : QV.ink
        return Chart {
            if let normal = one.normal {
                RectangleMark(xStart: .value("From", start - 1), xEnd: .value("To", p.end + 1),
                              yStart: .value("Low", normal.lowerBound), yEnd: .value("High", normal.upperBound))
                    .foregroundStyle(QV.raised)
            }
            ForEach(Array(one.points.enumerated()), id: \.offset) { _, point in
                LineMark(x: .value("Day", point.day), y: .value(one.title, point.value), series: .value("Run", point.run))
                    .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 2))
                if one.points.count <= 45 {
                    PointMark(x: .value("Day", point.day), y: .value(one.title, point.value)).foregroundStyle(color).symbolSize(22)
                }
            }
        }
        .chartXScale(domain: (start - 1)...(p.end + 1))
        .chartYScale(domain: (low - pad)...(high + pad))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { value in
                AxisValueLabel { if let day = value.as(Int.self) { Text(fmt.date(day)).font(QVFont.text(12)).foregroundStyle(QV.muted) } }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(QV.grid)
                AxisValueLabel { if let v = value.as(Double.self) { Text(Fmt.num(v)).font(QVFont.text(12)).foregroundStyle(QV.muted) } }
            }
        }
    }
}
