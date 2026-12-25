import SwiftUI

struct SwimmingPage: View {
    @Environment(AppState.self) private var state
    var sample: Dashboard

    var body: some View {
        let data = sample.data, p = Period.make(state.periodKey, data: data)
        let keep = SportFilter.keep(.swimming, state.filters[.swimming])
        let swims = data.current(.swimming, p, where: keep)
        Page(title: "Swimming", sport: .swimming) {
            PeriodLine(data: data, period: p, sport: .swimming)
            if swims.isEmpty {
                EmptyPeriodCard(filtered: keep != nil)
            } else {
                kpis(data, p, swims, keep)
                more(data, swims)
                SplitVolumeCard(data: data, period: p, workouts: swims, sport: .swimming,
                                solid: ("Pool", { $0.openWater != true }), patterned: ("Open water", { $0.openWater == true }), word: "swim")
                perSwim(data, p, swims)
                ZonesCard(workouts: swims, zones: sample.zones, word: "swim")
                table(data, swims)
            }
        }
    }

    /// Average pace in seconds per 100 m: total time over total distance.
    private static func pace(_ ws: [DashWorkout]) -> Double? { Stats.pace(ws).map { $0 / 10 } }

    private func kpis(_ data: TrainingData, _ p: Period, _ swims: [DashWorkout], _ keep: ((DashWorkout) -> Bool)?) -> some View {
        func delta(_ f: @escaping ([DashWorkout]) -> Double?, _ kind: DeltaKind = .amount) -> Delta? {
            data.delta(f, sport: .swimming, period: p, kind: kind, compare: state.compareOn, where: keep)
        }
        let hr = Stats.heartRate(swims), pace = Self.pace(swims)
        return KPIRow(items: [
            .init(label: "Distance", value: Fmt.km(Stats.distance(swims)), unit: "km", delta: delta { Stats.distance($0) }),
            .init(label: "Sessions", value: String(swims.count), delta: delta({ Double($0.count) }, .count)),
            .init(label: "Time", value: Fmt.hm(Stats.seconds(swims)), delta: delta { Stats.seconds($0) }),
            .init(label: "Avg pace", value: pace.map { Fmt.mmss($0) } ?? "No data", unit: pace == nil ? "" : "/100 m", delta: delta(Stats.speed, .speed)),
            .init(label: "Avg heart rate", value: hr.map { String(Fmt.roundInt($0)) } ?? "No data", unit: hr == nil ? "" : "bpm", delta: delta(Stats.heartRate, .heartRate)),
        ])
    }

    /// Figures that only some swims have. Each says how many swims it comes from.
    @ViewBuilder private func more(_ data: TrainingData, _ swims: [DashWorkout]) -> some View {
        let fmt = data.fmt
        let counted = swims.filter { $0.swolf != nil }
        let longest = swims.max { ($0.distanceKm ?? 0) < ($1.distanceKm ?? 0) }
        let fastest = swims.filter { $0.paceSecondsPer100m != nil }.min { $0.paceSecondsPer100m! < $1.paceSecondsPer100m! }
        let note = { (text: String) in Delta(direction: nil, text: text) }
        let items: [KPIRow.Item?] = [
            Stats.weighted(counted) { $0.swolf }.map {
                .init(label: "SWOLF", value: Fmt.num($0), delta: note("Lower is better")) },
            Stats.weighted(swims) { $0.strokeRate }.map { .init(label: "Stroke rate", value: Fmt.num($0), unit: "per min", delta: note("")) },
            longest.flatMap { w in w.distanceKm.map {
                .init(label: "Longest swim", value: Fmt.num($0 * 1000), unit: "m", delta: note("\(w.title), \(fmt.date(w.day))")) } },
            fastest.flatMap { w in w.paceSecondsPer100m.map {
                .init(label: "Fastest pace", value: Fmt.mmss($0), unit: "/100 m", delta: note("\(w.title), \(fmt.date(w.day))")) } },
        ]
        let shown = items.compactMap { $0 }
        if !shown.isEmpty { KPIRow(items: shown) }
    }

    private func perSwim(_ data: TrainingData, _ p: Period, _ swims: [DashWorkout]) -> some View {
        let fmt = data.fmt
        let pool = swims.filter { $0.openWater != true }, open = swims.filter { $0.openWater == true }
        let hasSwolf = swims.contains { $0.swolf != nil }
        let mark: (DashWorkout) -> MarkKind = { $0.openWater == true ? .square : .dot }
        var panels = [
            WorkoutPanel(title: "Pace, min per 100 m (faster is higher)", color: Sport.swimming.color, height: 190,
                         value: { $0.paceSecondsPer100m }, format: { Fmt.mmss($0) }, steps: [2, 5, 10, 15, 30, 60], inverted: true, mark: mark,
                         trend: pool.count >= 5 ? Trend.line(pool.sorted { $0.day < $1.day }, value: { $0.paceSecondsPer100m }, period: p, data: data) : []),
            WorkoutPanel(title: "Average heart rate, bpm", color: QV.heart, height: 120,
                         value: { $0.heartRate }, format: { Fmt.num($0) }, marksMissing: true, mark: mark),
        ]
        if hasSwolf {
            panels.append(WorkoutPanel(title: "SWOLF, pool swims only (more efficient is higher)", color: Sport.swimming.color, height: 120,
                                       value: { $0.swolf }, format: { Fmt.num($0) }, inverted: true, mark: mark))
        }
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: hasSwolf ? "Pace, heart rate and SWOLF per swim" : "Pace and heart rate per swim") {
                HStack(spacing: 16) {
                    if !pool.isEmpty { ShapeLegend(kind: .dot, text: "Pool") }
                    if !open.isEmpty { ShapeLegend(kind: .square, text: "Open water") }
                    if pool.count >= 5 { DashLegend(text: "\(p.isLong ? "Monthly average of" : "Trend of") pool swims") }
                }
            }
            WorkoutPanels(workouts: swims, period: p, panels: panels) { w in
                ["\(w.paceSecondsPer100m.map { Fmt.mmss($0) + " /100 m" } ?? "No pace") · \(w.heartRate.map { "\(Fmt.roundInt($0)) bpm" } ?? "No heart rate")",
                 "\(w.title)\(w.distanceKm.map { ", \(Fmt.num($0 * 1000)) m" } ?? "")\(w.swolf.map { ", SWOLF \(Fmt.num($0))" } ?? "")",
                 "\(Fmt.weekday(w.day)) \(fmt.date(w.day))"]
            }
        }
        .card()
        .id("pace")
    }

    private func table(_ data: TrainingData, _ swims: [DashWorkout]) -> some View {
        let columns: [WorkoutColumn] = [
            .date(data.fmt),
            WorkoutColumn(id: "title", title: "Swim", wide: true, sort: { .text($0.title) }, text: { $0.title }),
            WorkoutColumn(id: "m", title: "Distance", trailing: true, sort: { $0.distanceKm.map { .number($0) } },
                          text: { $0.distanceKm.map { Fmt.num($0 * 1000) + " m" } }),
            .time,
            WorkoutColumn(id: "pace", title: "Pace", trailing: true, sort: { $0.paceSecondsPer100m.map { .number($0) } },
                          text: { $0.paceSecondsPer100m.map { Fmt.mmss($0) + " /100 m" } }),
            WorkoutColumn(id: "swolf", title: "SWOLF", trailing: true, sort: { $0.swolf.map { .number($0) } },
                          text: { w in w.swolf.map { Fmt.num($0) } ?? (w.openWater == true ? "Open water" : nil) }),
            .heartRate,
        ]
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "All swims") { Text(Fmt.plural(swims.count, "swim")).font(QVFont.text()).foregroundStyle(QV.muted) }
            WorkoutTable(columns: columns, workouts: swims)
        }
        .card()
        .id("swims")
    }
}
