import SwiftUI

/// Every workout of the period in one table.
struct WorkoutsPage: View {
    @Environment(AppState.self) private var state
    var sample: Dashboard

    var body: some View {
        let data = sample.data, p = Period.make(state.periodKey, data: data)
        let sport = state.workoutsSport.flatMap { data.sports.contains($0) ? $0 : nil }
        let workouts = data.current(sport, p)
        Page(title: "All workouts") {
            HStack {
                Text(data.fmt.span(p.start, p.end)).font(QVFont.text()).foregroundStyle(QV.muted)
                Spacer(minLength: 16)
                Segmented(label: "Sport", options: [(value: Sport?.none, title: "All")] + data.sports.map { (value: Optional($0), title: $0.title) },
                          selection: Binding(get: { sport }, set: { state.workoutsSport = $0 }))
            }
            .padding(.top, -6).padding(.bottom, -8)
            if workouts.isEmpty {
                EmptyPeriodCard(filtered: sport != nil)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    CardHeader(title: Fmt.plural(workouts.count, "workout")) {
                        Text("\(Fmt.hm(Stats.seconds(workouts))) in total").font(QVFont.text()).foregroundStyle(QV.muted)
                    }
                    WorkoutTable(columns: Self.columns(data.fmt), workouts: workouts, limit: 20, opens: { $0.sport.hasPage }) { state.open($0) }
                }
                .card()
                .id("list")
            }
        }
    }

    /// One table for every sport: a column shows what fits the row.
    static func columns(_ fmt: Fmt) -> [WorkoutColumn] {
        [
            WorkoutColumn(id: "title", title: "Workout", wide: true, showsIcon: true, sort: { .text($0.title) }, text: { $0.title }),
            .date(fmt),
            WorkoutColumn(id: "size", title: "Distance or volume", trailing: true,
                          sort: { w in (w.distanceKm ?? w.volumeKg.map { $0 / 1e6 }).map { .number($0) } },
                          text: { w in w.distanceKm.map { Fmt.num($0, 2) + " km" } ?? w.volumeKg.map { Fmt.num($0) + " kg" } }),
            .time,
            WorkoutColumn(id: "rate", title: "Pace, speed or sets", trailing: true,
                          sort: { w in (w.speedKmh ?? w.sets.map { Double($0) / 1e3 }).map { .number($0) } },
                          text: { w in
                              if w.sport == .running { return w.paceSecondsPerKm.map { Fmt.mmss($0) + " /km" } }
                              return w.speedKmh.map { Fmt.num($0, 1) + " km/h" } ?? w.sets.map { Fmt.plural($0, "set") }
                          }),
            .heartRate,
        ]
    }
}
