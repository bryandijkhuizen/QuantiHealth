import Charts
import SwiftUI

/// Weight from Apple Health and everything logged in Progressa, one chart per kind.
struct BodyPage: View {
    @Environment(AppState.self) private var state
    @Environment(\.pageWidth) private var pageWidth
    var sample: Dashboard

    var body: some View {
        let data = sample.data, p = Period.make(state.periodKey, data: data)
        Page(title: "Body", compare: false) {
            if let body = state.body {
                let series = body.series(from: p.start, to: p.end)
                if series.isEmpty {
                    message("No measurements yet", "Weight comes from Apple Health. Body fat and circumferences appear here once you log them in Progressa.")
                } else {
                    KPIRow(items: series.prefix(4).map { one in
                        .init(label: one.title, value: Fmt.num(one.latest.value, 1), unit: one.unit,
                              delta: Delta(direction: nil, text: data.fmt.date(one.latest.day)))
                    })
                    if let weight = series.first(where: { $0.type == "weight" }) { chartCard(weight, data.fmt, p, height: 220) }
                    let rest = series.filter { $0.type != "weight" }
                    if !rest.isEmpty {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: QV.gap, alignment: .top), count: pageWidth < 900 ? 1 : 2), spacing: QV.gap) {
                            ForEach(rest) { chartCard($0, data.fmt, p, height: 140) }
                        }
                    }
                    PageNote(text: "Weight comes from Apple Health; the other measurements are logged in Progressa.")
                }
            } else {
                message("Loading your measurements", "They appear here as soon as the server answers.")
            }
        }
    }

    private func message(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(QVFont.head(20)).foregroundStyle(QV.ink)
            Text(text).font(QVFont.text()).foregroundStyle(QV.muted).frame(maxWidth: 620, alignment: .leading)
        }
        .card()
    }

    private func chartCard(_ one: BodyMeasurements.Series, _ fmt: Fmt, _ p: Period, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: one.title) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Fmt.num(one.latest.value, 1)).font(QVFont.head(20)).monospacedDigit().foregroundStyle(QV.ink)
                    Text(one.unit).font(QVFont.text(13)).foregroundStyle(QV.muted)
                }
            }
            if one.points.isEmpty {
                Text("Not measured in this period. Last measured \(fmt.date(one.latest.day)).")
                    .font(QVFont.text()).foregroundStyle(QV.muted)
            } else {
                Text(BodyMeasurements.changeText(one.change, unit: one.unit)).font(QVFont.text(13)).foregroundStyle(QV.muted).padding(.bottom, 10)
                chart(one, fmt, p).frame(height: height)
            }
        }
        .card()
        .id(one.type)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(one.title), \(Fmt.num(one.latest.value, 1)) \(one.unit), \(BodyMeasurements.changeText(one.change, unit: one.unit))")
    }

    /// Straight lines between measurements, a dot on each one, one y-axis that fits the values.
    private func chart(_ one: BodyMeasurements.Series, _ fmt: Fmt, _ p: Period) -> some View {
        let values = one.points.map(\.value)
        let low = values.min() ?? 0, high = values.max() ?? 1
        let pad = max((high - low) * 0.15, 0.5)
        // The whole period, so a single measurement sits where it was taken; all time starts at the first one.
        let start = p.key == .all ? (one.points.first?.day ?? p.start) : p.start
        return Chart(Array(one.points.enumerated()), id: \.offset) { _, point in
            LineMark(x: .value("Day", point.day), y: .value(one.title, point.value))
                .foregroundStyle(QV.ink).lineStyle(StrokeStyle(lineWidth: 2))
            if one.points.count <= 60 {
                PointMark(x: .value("Day", point.day), y: .value(one.title, point.value))
                    .foregroundStyle(QV.ink).symbolSize(28)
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
                AxisValueLabel { if let v = value.as(Double.self) { Text(Fmt.num(v, 1)).font(QVFont.text(12)).foregroundStyle(QV.muted) } }
            }
        }
    }
}
