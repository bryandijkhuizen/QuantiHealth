import Charts
import SwiftUI

/// One chart of a value per workout, on a time axis.
struct WorkoutPanel {
    var title: String
    var color: Color
    var height: CGFloat
    var value: (DashWorkout) -> Double?
    var format: (Double) -> String
    /// Candidate distances between grid lines; the first that gives at most five is used.
    var steps: [Double] = [1, 2, 5, 10, 20, 50, 100]
    /// Lower values are drawn higher: for pace, where faster is higher.
    var inverted = false
    /// Mark workouts without a value with a cross, and break the line there.
    var marksMissing = false
    var mark: (DashWorkout) -> MarkKind = { _ in .dot }
    var trend: [Trend.Point?] = []
    /// A second value per workout in the same unit, drawn as an open ring (normalized next to average power).
    var second: ((DashWorkout) -> Double?)?
    /// Workouts that were a record at the time: a green diamond.
    var records: Set<String> = []
}

/// Panels under each other on one shared time axis with one cursor. Never two y-axes in one panel.
/// Lines are straight, and a gap of more than ten days between workouts stays open.
struct WorkoutPanels: View {
    /// Any order.
    var workouts: [DashWorkout]
    var period: Period
    var panels: [WorkoutPanel]
    var tip: (DashWorkout) -> [String]

    @State private var selected: DashWorkout?

    private static let axisWidth: CGFloat = 38

    private var sorted: [DashWorkout] {
        workouts.sorted { $0.day != $1.day ? $0.day < $1.day : $0.startMinute < $1.startMinute }
    }

    var body: some View {
        let ws = sorted
        if ws.isEmpty {
            Text("Nothing recorded in this period.").font(QVFont.text()).foregroundStyle(QV.muted)
        } else {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(Array(panels.enumerated()), id: \.offset) { i, panel in
                    VStack(alignment: .leading, spacing: 14) {
                        Text(panel.title).font(QVFont.text(12, .medium)).foregroundStyle(QV.ink)
                        chart(panel, ws, showsDates: i == panels.count - 1, showsTip: i == 0)
                            .frame(height: panel.height + (i == panels.count - 1 ? 22 : 0))
                    }
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private struct Scale {
        var lo: Double, hi: Double, step: Double
        var ticks: [Double] { stride(from: lo, through: hi + 1e-9, by: step).map { $0 } }
    }

    private func scale(_ panel: WorkoutPanel, _ ws: [DashWorkout]) -> Scale {
        let values = ws.compactMap(panel.value) + (panel.second.map { ws.compactMap($0) } ?? [])
        let a = values.min() ?? 0, b = values.max() ?? 1
        let pad = (b - a) * 0.08
        let step = panel.steps.first { (b - a + 2 * pad) / $0 <= 5 } ?? 100
        var lo = ((a - pad) / step).rounded(.down) * step, hi = ((b + pad) / step).rounded(.up) * step
        if hi <= lo { lo -= step; hi += step }
        return Scale(lo: lo, hi: hi, step: step)
    }

    /// Dates along the bottom: Mondays for short periods, first days of the month for long ones.
    private func dateTicks(width: CGFloat) -> [(Day, String)] {
        let length = Double(period.end - period.start)
        var out: [(Day, String)] = []
        if !period.isLong {
            let step = 7 * max(1, Int((56 / (Double(width) / (length / 7))).rounded(.up)))
            var d = DayMath.weekStart(period.start) + 7
            while d <= period.end { out.append((d, Fmt.dayMonth(d))); d += step }
        } else {
            let step = max(1, Int((52 / (Double(width) / (length / 30.4))).rounded(.up)))
            var d = DayMath.monthEnd(period.start - 1) + 1
            if d < period.start { d = DayMath.monthEnd(period.start) + 1 }
            var i = 0
            while d <= period.end {
                if i % step == 0 {
                    let c = DayMath.ymd(d)
                    out.append((d, DayMath.months[c.month - 1] + (c.month == 1 ? " ’\(String(c.year).suffix(2))" : "")))
                }
                i += 1
                d = DayMath.monthEnd(d) + 1
            }
        }
        return out
    }

    private struct Segment: Identifiable {
        var id: Int
        var points: [(day: Double, value: Double)]
    }

    /// Consecutive workouts no more than ten days apart form one line; a longer pause leaves a gap.
    private func segments(_ panel: WorkoutPanel, _ ws: [DashWorkout]) -> [Segment] {
        var out: [Segment] = [], previous: Day?
        for w in ws {
            guard let v = panel.value(w) else {
                if panel.marksMissing { previous = nil }
                continue
            }
            if let p = previous, w.day - p <= 10, !out.isEmpty {
                out[out.count - 1].points.append((Double(w.day), v))
            } else {
                out.append(Segment(id: out.count, points: [(Double(w.day), v)]))
            }
            previous = w.day
        }
        return out
    }

    private func trendSegments(_ panel: WorkoutPanel) -> [Segment] {
        var out: [Segment] = [], open = false
        for point in panel.trend {
            guard let point else { open = false; continue }
            if open { out[out.count - 1].points.append((point.day, point.value)) }
            else { out.append(Segment(id: out.count, points: [(point.day, point.value)])); open = true }
        }
        return out.filter { $0.points.count > 1 }
    }

    private func chart(_ panel: WorkoutPanel, _ ws: [DashWorkout], showsDates: Bool, showsTip: Bool) -> some View {
        let s = scale(panel, ws)
        // An inverted panel plots the negated value, so that lower values sit higher on a normal axis.
        let sign: Double = panel.inverted ? -1 : 1
        let domain = panel.inverted ? (-s.hi)...(-s.lo) : s.lo...s.hi
        let size: CGFloat = ws.count > 60 ? 8 : 10.5
        return GeometryReader { geo in
            let ticks = dateTicks(width: geo.size.width - Self.axisWidth - 12)
            Chart {
                ForEach(segments(panel, ws)) { segment in
                    ForEach(Array(segment.points.enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value("Day", p.day), y: .value(panel.title, p.value * sign), series: .value("Line", "l\(segment.id)"))
                            .interpolationMethod(.linear)
                            .lineStyle(StrokeStyle(lineWidth: 1))
                            .foregroundStyle(panel.color.opacity(0.36))
                    }
                }
                ForEach(trendSegments(panel)) { segment in
                    ForEach(Array(segment.points.enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value("Day", p.day), y: .value(panel.title, p.value * sign), series: .value("Line", "t\(segment.id)"))
                            .interpolationMethod(.linear)
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [7, 4]))
                            .foregroundStyle(QV.ink)
                    }
                }
                ForEach(ws) { w in
                    if let second = panel.second, let v = second(w) {
                        PointMark(x: .value("Day", Double(w.day)), y: .value(panel.title, v * sign))
                            .symbol { Circle().stroke(QV.muted, lineWidth: 1.6).frame(width: size - 2, height: size - 2) }
                    }
                    if let v = panel.value(w) {
                        let record = panel.records.contains(w.id), kind = record ? MarkKind.diamond : panel.mark(w)
                        PointMark(x: .value("Day", Double(w.day)), y: .value(panel.title, v * sign))
                            .symbol {
                                MarkShape(kind: kind).fill(record ? QV.ok : panel.color)
                                    .overlay(MarkShape(kind: kind).stroke(QV.card, lineWidth: 1.5))
                                    .frame(width: record ? size + 3 : size, height: record ? size + 3 : size)
                            }
                    } else if panel.marksMissing {
                        PointMark(x: .value("Day", Double(w.day)), y: .value(panel.title, panel.inverted ? -s.hi : s.lo))
                            .symbol { MarkShape(kind: .cross).stroke(QV.muted, lineWidth: 1.8).frame(width: 11, height: 11).offset(y: -8) }
                    }
                }
                if let selected {
                    RuleMark(x: .value("Day", Double(selected.day)))
                        .foregroundStyle(QV.ink.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            if showsTip { ChartTip(lines: tip(selected)).fixedSize().offset(y: 34) }
                        }
                    if let v = panel.value(selected) {
                        PointMark(x: .value("Day", Double(selected.day)), y: .value(panel.title, v * sign))
                            .symbol { Circle().stroke(QV.ink, lineWidth: 1.5).frame(width: 16, height: 16) }
                    }
                }
            }
            .chartXScale(domain: Double(period.start) - 0.5...Double(period.end) + 0.5)
            .chartYScale(domain: domain)
            .chartLegend(.hidden)
            .chartXAxis {
                AxisMarks(values: ticks.map { Double($0.0) }) { value in
                    AxisGridLine().foregroundStyle(QV.grid)
                    if showsDates {
                        AxisValueLabel(anchor: .top) {
                            if let d = value.as(Double.self), let tick = ticks.first(where: { Double($0.0) == d }) {
                                Text(tick.1).font(QVFont.text(12)).foregroundStyle(QV.muted)
                            }
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: s.ticks.map { $0 * sign }) { value in
                    AxisGridLine().foregroundStyle(QV.grid)
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(panel.format(v * sign)).font(QVFont.text(12)).foregroundStyle(QV.muted)
                                .frame(width: Self.axisWidth, alignment: .trailing)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point):
                            guard let frame = proxy.plotFrame, let day: Double = proxy.value(atX: point.x - geo[frame].minX) else { return }
                            selected = ws.min { abs(Double($0.day) - day) < abs(Double($1.day) - day) }
                        case .ended:
                            selected = nil
                        }
                    }
            }
        }
        .accessibilityLabel(panel.title)
    }
}
