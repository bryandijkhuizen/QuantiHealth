import SwiftUI

struct CyclingPage: View {
    @Environment(AppState.self) private var state
    var sample: Dashboard

    var body: some View {
        let data = sample.data, p = Period.make(state.periodKey, data: data)
        let keep = SportFilter.keep(.cycling, state.filters[.cycling])
        let rides = data.current(.cycling, p, where: keep)
        Page(title: "Cycling", sport: .cycling) {
            PeriodLine(data: data, period: p, sport: .cycling)
            if rides.isEmpty {
                EmptyPeriodCard(filtered: keep != nil)
            } else {
                kpis(data, p, rides, keep)
                InsightsCard(insights: Insights.forSport(.cycling, data, p, filter: keep))
                more(data, rides)
                SplitVolumeCard(data: data, period: p, workouts: rides, sport: .cycling,
                                solid: ("Outdoor", { $0.indoor != true }), patterned: ("Indoor", { $0.indoor == true }), word: "ride")
                perRide(data, p, rides)
                TwoCards {
                    ZonesCard(workouts: rides, zones: sample.zones, word: "ride")
                } second: {
                    bests(data, rides)
                }
                table(data, rides)
            }
        }
    }

    private func kpis(_ data: TrainingData, _ p: Period, _ rides: [DashWorkout], _ keep: ((DashWorkout) -> Bool)?) -> some View {
        func delta(_ f: @escaping ([DashWorkout]) -> Double?, _ kind: DeltaKind = .amount) -> Delta? {
            data.delta(f, sport: .cycling, period: p, kind: kind, compare: state.compareOn, where: keep)
        }
        let hr = Stats.heartRate(rides)
        return KPIRow(items: [
            .init(label: "Distance", value: Fmt.km(Stats.distance(rides)), unit: "km", delta: delta { Stats.distance($0) }),
            .init(label: "Sessions", value: String(rides.count), delta: delta({ Double($0.count) }, .count)),
            .init(label: "Time", value: Fmt.hm(Stats.seconds(rides)), delta: delta { Stats.seconds($0) }),
            .init(label: "Avg speed", value: Stats.speed(rides).map { Fmt.num($0, 1) } ?? "No data", unit: "km/h", delta: delta(Stats.speed, .speed)),
            .init(label: "Avg heart rate", value: hr.map { String(Fmt.roundInt($0)) } ?? "No data", unit: hr == nil ? "" : "bpm", delta: delta(Stats.heartRate, .heartRate)),
        ])
    }

    /// Figures that only some rides have. Each says how many rides it comes from.
    @ViewBuilder private func more(_ data: TrainingData, _ rides: [DashWorkout]) -> some View {
        let fmt = data.fmt
        let powered = rides.filter { $0.powerWatts != nil }, outdoor = rides.filter { $0.indoor != true && $0.climbMeters != nil }
        let longest = rides.max { ($0.distanceKm ?? 0) < ($1.distanceKm ?? 0) }
        let note = { (text: String) in Delta(direction: nil, text: text) }
        let items: [KPIRow.Item?] = [
            Stats.weighted(powered) { $0.powerWatts }.map {
                .init(label: "Average power", value: String(Fmt.roundInt($0)), unit: "W", delta: note("From \(Fmt.plural(powered.count, "ride")) with a power meter")) },
            Stats.weighted(powered) { $0.normalizedPowerWatts }.map {
                .init(label: "Normalized", value: String(Fmt.roundInt($0)), unit: "W", delta: note("Power, same rides")) },
            Stats.weighted(rides) { $0.cadence }.map { .init(label: "Cadence", value: String(Fmt.roundInt($0)), unit: "rpm", delta: note("")) },
            longest.flatMap { w in w.distanceKm.map {
                .init(label: "Longest ride", value: Fmt.num($0, 1), unit: "km", delta: note("\(w.title), \(fmt.date(w.day))")) } },
            outdoor.isEmpty ? nil : .init(label: "Climb", value: Fmt.num(Stats.sum(outdoor) { $0.climbMeters }), unit: "m",
                                          delta: note("From \(Fmt.plural(outdoor.count, "outdoor ride"))")),
        ]
        let shown = items.compactMap { $0 }
        if !shown.isEmpty { KPIRow(items: shown) }
    }

    private func perRide(_ data: TrainingData, _ p: Period, _ rides: [DashWorkout]) -> some View {
        let fmt = data.fmt
        let indoor = rides.filter { $0.indoor == true }, outdoor = rides.filter { $0.indoor != true }
        let hasPower = rides.contains { $0.powerWatts != nil }
        // The trend follows the kind of ride there is most of: indoor and outdoor speeds do not compare.
        let mostlyIndoor = indoor.count * 2 >= rides.count, trendRides = mostlyIndoor ? indoor : outdoor
        let mark: (DashWorkout) -> MarkKind = { $0.indoor == true ? .square : .dot }
        var panels = [
            WorkoutPanel(title: "Average speed, km/h", color: Sport.cycling.color, height: 170,
                         value: { $0.speedKmh }, format: { Fmt.num($0, 1) }, mark: mark,
                         trend: trendRides.count >= 5 ? Trend.line(trendRides.sorted { $0.day < $1.day }, value: { $0.speedKmh }, period: p, data: data) : []),
            WorkoutPanel(title: "Average heart rate, bpm", color: QV.heart, height: 120,
                         value: { $0.heartRate }, format: { Fmt.num($0) }, marksMissing: true, mark: mark),
        ]
        if hasPower {
            panels.append(WorkoutPanel(title: "Power, W (only rides with a power meter)", color: Sport.cycling.color, height: 130,
                                       value: { $0.powerWatts }, format: { Fmt.num($0) }, mark: mark, second: { $0.normalizedPowerWatts }))
        }
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: hasPower ? "Speed, heart rate and power per ride" : "Speed and heart rate per ride") {
                HStack(spacing: 16) {
                    if !outdoor.isEmpty { ShapeLegend(kind: .dot, text: "Outdoor") }
                    if !indoor.isEmpty { ShapeLegend(kind: .square, text: "Indoor") }
                    if trendRides.count >= 5 { DashLegend(text: "\(p.isLong ? "Monthly average of" : "Trend of") \(mostlyIndoor ? "indoor" : "outdoor") rides") }
                    if hasPower {
                        HStack(spacing: 6) {
                            Circle().stroke(QV.muted, lineWidth: 1.6).frame(width: 9, height: 9).accessibilityHidden(true)
                            LegendText(text: "Normalized power")
                        }
                    }
                }
            }
            WorkoutPanels(workouts: rides, period: p, panels: panels) { w in
                ["\(w.speedKmh.map { Fmt.num($0, 1) + " km/h" } ?? "No speed") · \(w.heartRate.map { "\(Fmt.roundInt($0)) bpm" } ?? "No heart rate")",
                 "\(w.title)\(w.distanceKm.map { ", \(Fmt.num($0, 1)) km" } ?? "")",
                 w.powerWatts.map { "\(Fmt.roundInt($0)) W\(w.normalizedPowerWatts.map { ", normalized \(Fmt.roundInt($0)) W" } ?? "")" },
                 "\(Fmt.weekday(w.day)) \(fmt.date(w.day))"].compactMap { $0 }
            }
        }
        .card()
        .id("pace")
    }

    private func bests(_ data: TrainingData, _ rides: [DashWorkout]) -> some View {
        let fmt = data.fmt, all = data.log.filter { $0.sport == .cycling }
        let rows: [(CyclingStats.Best, String)] = [
            CyclingStats.best("Longest ride", in: rides, all: all) { $0.distanceKm }.map { ($0, Fmt.num($0.value, 1) + " km") },
            CyclingStats.best("Longest time", in: rides, all: all) { $0.seconds }.map { ($0, Fmt.hm($0.value)) },
            CyclingStats.best("Fastest average", in: rides, all: all) { $0.speedKmh }.map { ($0, Fmt.num($0.value, 1) + " km/h") },
            CyclingStats.best("Most climb", in: rides, all: all) { $0.climbMeters }.map { ($0, "\(Fmt.roundInt($0.value)) m") },
            CyclingStats.best("Normalized power", in: rides, all: all) { $0.normalizedPowerWatts }.map { ($0, "\(Fmt.roundInt($0.value)) W") },
        ].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Bests")
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 0) {
                TableHead(titles: [("Best", false), ("Value", true), ("Date", false), ("", false)])
                ForEach(rows, id: \.0.id) { best, value in
                    Rectangle().fill(QV.line).frame(height: 1).gridCellColumns(4)
                    GridRow {
                        Text(best.label).font(QVFont.text()).foregroundStyle(QV.ink).frame(maxWidth: .infinity, alignment: .leading)
                        Text(value).font(QVFont.head(15)).foregroundStyle(QV.ink)
                        Text(fmt.date(best.workout.day)).font(QVFont.text()).foregroundStyle(QV.muted)
                        if best.isRecord { RecordTag() } else { Text("") }
                    }
                    .padding(.vertical, 10)
                }
            }
            Spacer(minLength: 0)
        }
        .card()
        .id("best")
    }

    private func table(_ data: TrainingData, _ rides: [DashWorkout]) -> some View {
        let columns: [WorkoutColumn] = [
            .date(data.fmt),
            WorkoutColumn(id: "title", title: "Ride", wide: true, sort: { .text($0.title) }, text: { $0.title }),
            .distance, .time, .speed, .heartRate,
            WorkoutColumn(id: "info", title: "Details", sort: { ($0.normalizedPowerWatts ?? $0.climbMeters.map { $0 / 1000 }).map { .number($0) } },
                          text: { w in
                              let parts = [w.powerWatts.map { "\(Fmt.roundInt($0)) W\(w.normalizedPowerWatts.map { " (norm. \(Fmt.roundInt($0)))" } ?? "")" },
                                           w.cadence.map { "\(Fmt.roundInt($0)) rpm" }, w.climbMeters.map { "\(Fmt.roundInt($0)) m climb" }].compactMap { $0 }
                              return parts.isEmpty ? nil : parts.joined(separator: " · ")
                          }),
        ]
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "All rides") { Text(Fmt.plural(rides.count, "ride")).font(QVFont.text()).foregroundStyle(QV.muted) }
            WorkoutTable(columns: columns, workouts: rides)
        }
        .card()
        .id("rides")
    }
}

extension WorkoutColumn {
    static let speed = WorkoutColumn(id: "v", title: "Speed", trailing: true, sort: { $0.speedKmh.map { .number($0) } },
                                     text: { $0.speedKmh.map { Fmt.num($0, 1) + " km/h" } })
}
