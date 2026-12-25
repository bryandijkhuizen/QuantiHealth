import Charts
import SwiftUI

struct SkatingPage: View {
    @Environment(AppState.self) private var state
    var sample: Dashboard

    var body: some View {
        let data = sample.data, p = Period.make(state.periodKey, data: data)
        let keep = SportFilter.keep(.skating, state.filters[.skating])
        let sessions = data.current(.skating, p, where: keep)
        let total = data.log.filter { $0.sport == .skating }.count, thin = total < SkatingStats.minimumSessions
        Page(title: "Skating", sport: .skating) {
            PeriodLine(data: data, period: p, sport: .skating)
            if sessions.isEmpty {
                EmptyPeriodCard(filtered: keep != nil)
            } else {
                let ice = sessions.filter { $0.onIce == true && $0.bestLapSeconds != nil }
                let withLaps = ice.filter { ($0.lapSeconds?.count ?? 0) > 1 }
                kpis(data, p, sessions, ice, keep)
                if thin {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(Fmt.plural(total, "session")) so far").font(QVFont.head(20)).foregroundStyle(QV.ink)
                        Text("Trends, insights and comparisons start at \(SkatingStats.minimumSessions) sessions, \(SkatingStats.minimumSessions - total) more from here. Until then you see each session on its own.")
                            .font(QVFont.text()).foregroundStyle(QV.muted).frame(maxWidth: 620, alignment: .leading)
                    }
                    .card()
                } else {
                    InsightsCard(insights: Insights.forSport(.skating, data, p, filter: keep))
                    SplitVolumeCard(data: data, period: p, workouts: sessions, sport: .skating,
                                    solid: ("Ice", { $0.onIce == true }), patterned: ("Road", { $0.onIce != true }), word: "session")
                    perSession(data, p, sessions)
                }
                if let shown = withLaps.first(where: { $0.id == state.lapSession }) ?? withLaps.first {
                    laps(data, withLaps, shown)
                }
                if !thin, !ice.isEmpty { bestLaps(data, p, ice) }
                table(data, sessions)
            }
        }
    }

    private func kpis(_ data: TrainingData, _ p: Period, _ sessions: [DashWorkout], _ ice: [DashWorkout], _ keep: ((DashWorkout) -> Bool)?) -> some View {
        func delta(_ f: @escaping ([DashWorkout]) -> Double?, _ kind: DeltaKind = .amount) -> Delta? {
            data.delta(f, sport: .skating, period: p, kind: kind, compare: state.compareOn, where: keep)
        }
        var items: [KPIRow.Item] = [
            .init(label: "Distance", value: Fmt.km(Stats.distance(sessions)), unit: "km", delta: delta { Stats.distance($0) }),
            .init(label: "Sessions", value: String(sessions.count), delta: delta({ Double($0.count) }, .count)),
            .init(label: "Time", value: Fmt.hm(Stats.seconds(sessions)), delta: delta { Stats.seconds($0) }),
            .init(label: "Avg speed", value: Stats.speed(sessions).map { Fmt.num($0, 1) } ?? "No data", unit: "km/h", delta: delta(Stats.speed, .speed)),
        ]
        if let best = ice.min(by: { $0.bestLapSeconds! < $1.bestLapSeconds! }) {
            items.append(.init(label: "Best lap, 400 m", value: Fmt.num(best.bestLapSeconds!, 1), unit: "s", delta: Delta(direction: nil, text: data.fmt.date(best.day))))
        }
        return KPIRow(items: items)
    }

    private func perSession(_ data: TrainingData, _ p: Period, _ sessions: [DashWorkout]) -> some View {
        let fmt = data.fmt
        let mark: (DashWorkout) -> MarkKind = { $0.onIce == true ? .dot : .square }
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Speed and heart rate per session") {
                HStack(spacing: 16) {
                    if sessions.contains(where: { $0.onIce == true }) { ShapeLegend(kind: .dot, text: "Ice") }
                    if sessions.contains(where: { $0.onIce != true }) { ShapeLegend(kind: .square, text: "Road") }
                }
            }
            WorkoutPanels(workouts: sessions, period: p, panels: [
                WorkoutPanel(title: "Average speed, km/h", color: Sport.skating.color, height: 150, value: { $0.speedKmh }, format: { Fmt.num($0, 1) }, mark: mark),
                WorkoutPanel(title: "Average heart rate, bpm", color: QV.heart, height: 120, value: { $0.heartRate }, format: { Fmt.num($0) }, marksMissing: true, mark: mark),
            ]) { w in
                ["\(w.speedKmh.map { Fmt.num($0, 1) + " km/h" } ?? "No speed") · \(w.heartRate.map { "\(Fmt.roundInt($0)) bpm" } ?? "No heart rate")",
                 "\(w.title)\(w.distanceKm.map { ", \(Fmt.num($0, 1)) km" } ?? "")",
                 "\(Fmt.weekday(w.day)) \(fmt.date(w.day))"]
            }
        }
        .card()
        .id("pace")
    }

    /// Every lap of one session. A faster lap is higher, like pace.
    private func laps(_ data: TrainingData, _ sessions: [DashWorkout], _ shown: DashWorkout) -> some View {
        let fmt = data.fmt, laps = shown.lapSeconds ?? []
        let best = laps.min() ?? 0, bestIndex = laps.firstIndex(of: best) ?? 0
        let lo = ((laps.min() ?? 0) - 1) / 5, hi = ((laps.max() ?? 1) + 1) / 5
        let a = lo.rounded(.down) * 5, b = hi.rounded(.up) * 5
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Lap times in one session") {
                Picker("Session", selection: Binding(get: { shown.id }, set: { state.lapSession = $0 })) {
                    ForEach(sessions) { w in
                        Text("\(Fmt.weekday(w.day)) \(fmt.date(w.day))\(w.distanceKm.map { ", \(Fmt.num($0, 1)) km" } ?? "")").tag(w.id)
                    }
                }
                .frame(width: 280)
            }
            Text("\(laps.count) laps of 400 m. Best \(Fmt.num(best, 1)) s\(SkatingStats.middleLap(laps).map { ", middle lap \(Fmt.num($0, 1)) s" } ?? "").")
                .font(QVFont.text()).foregroundStyle(QV.muted).padding(.top, -6).padding(.bottom, 12)
            Chart {
                ForEach(Array(laps.enumerated()), id: \.offset) { i, v in
                    LineMark(x: .value("Lap", i + 1), y: .value("Seconds", -v))
                        .interpolationMethod(.linear).lineStyle(StrokeStyle(lineWidth: 1)).foregroundStyle(Sport.skating.color.opacity(0.5))
                }
                ForEach(Array(laps.enumerated()), id: \.offset) { i, v in
                    let isBest = i == bestIndex
                    PointMark(x: .value("Lap", i + 1), y: .value("Seconds", -v))
                        .symbol {
                            MarkShape(kind: isBest ? .diamond : .dot).fill(isBest ? QV.ok : Sport.skating.color)
                                .overlay(MarkShape(kind: isBest ? .diamond : .dot).stroke(QV.card, lineWidth: 1.5))
                                .frame(width: isBest ? 13 : 9, height: isBest ? 13 : 9)
                        }
                        .annotation(position: .top, spacing: 4) {
                            if isBest { Text("Best \(Fmt.num(v, 1)) s").font(QVFont.text(12, .medium)).foregroundStyle(QV.ink) }
                        }
                        .accessibilityLabel("Lap \(i + 1)")
                        .accessibilityValue("\(Fmt.num(v, 1)) seconds\(isBest ? ", best lap of this session" : "")")
                }
            }
            .chartYScale(domain: (-b)...(-a))
            .chartXScale(domain: 0.5...(Double(max(laps.count, 2)) + 0.5))
            .chartLegend(.hidden)
            .chartXAxis {
                AxisMarks(values: Array(stride(from: 1, through: max(laps.count, 1), by: 10))) { value in
                    AxisGridLine().foregroundStyle(QV.grid)
                    AxisValueLabel {
                        if let n = value.as(Int.self) { Text("Lap \(n)").font(QVFont.text(12)).foregroundStyle(QV.muted) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: Array(stride(from: -b, through: -a, by: 5))) { value in
                    AxisGridLine().foregroundStyle(QV.grid)
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text("\(Fmt.num(-v)) s").font(QVFont.text(12)).foregroundStyle(QV.muted) }
                    }
                }
            }
            .frame(height: 210)
            .padding(.top, 18)
            .accessibilityLabel("Lap times, faster is higher")
        }
        .card()
        .id("laps")
    }

    private func bestLaps(_ data: TrainingData, _ p: Period, _ ice: [DashWorkout]) -> some View {
        let fmt = data.fmt
        let records = Records.atTheTime(data.log.filter { $0.sport == .skating }, higherIsBetter: false) { $0.bestLapSeconds }
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Best lap per ice session") { ShapeLegend(kind: .diamond, text: "Record at the time", color: QV.ok) }
            WorkoutPanels(workouts: ice, period: p, panels: [
                WorkoutPanel(title: "Best 400 m lap, seconds (faster is higher)", color: Sport.skating.color, height: 190,
                             value: { $0.bestLapSeconds }, format: { Fmt.num($0, 1) }, steps: [0.5, 1, 2, 5, 10], inverted: true, records: records),
            ]) { w in
                ["\(Fmt.num(w.bestLapSeconds ?? 0, 1)) s best lap\(records.contains(w.id) ? ", record" : "")",
                 "\(w.distanceKm.map { Fmt.num($0, 1) + " km" } ?? "")\(w.speedKmh.map { ", \(Fmt.num($0, 1)) km/h" } ?? "")",
                 "\(Fmt.weekday(w.day)) \(fmt.date(w.day))"]
            }
        }
        .card()
        .id("best")
    }

    private func table(_ data: TrainingData, _ sessions: [DashWorkout]) -> some View {
        let columns: [WorkoutColumn] = [
            .date(data.fmt),
            WorkoutColumn(id: "title", title: "Session", wide: true, sort: { .text($0.title) }, text: { $0.title }),
            .distance, .time, .speed, .heartRate,
            WorkoutColumn(id: "lap", title: "Best lap", trailing: true, sort: { $0.bestLapSeconds.map { .number($0) } },
                          text: { w in w.bestLapSeconds.map { Fmt.num($0, 1) + " s" } ?? (w.onIce == true ? nil : "Road") }),
        ]
        let road = sessions.contains { $0.onIce != true }
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "All sessions") {
                Text(Fmt.plural(sessions.count, "session") + (road ? ". Road sessions have no laps" : "")).font(QVFont.text()).foregroundStyle(QV.muted)
            }
            WorkoutTable(columns: columns, workouts: sessions)
        }
        .card()
        .id("sess")
    }
}
