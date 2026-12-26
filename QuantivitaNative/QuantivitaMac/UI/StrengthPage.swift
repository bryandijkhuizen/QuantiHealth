import SwiftUI

struct StrengthPage: View {
    @Environment(AppState.self) private var state
    @Environment(\.pageWidth) private var width
    var sample: Dashboard

    var body: some View {
        let data = sample.data, p = Period.make(state.periodKey, data: data)
        let sessions = data.current(.strength, p)
        Page(title: "Strength", sport: .strength) {
            PeriodLine(data: data, period: p)
            if sessions.isEmpty {
                EmptyPeriodCard()
            } else {
                let lifts = StrengthStats.lifts(sessions)
                // The chosen exercise may not occur in this period: fall back to one that does.
                let weighted = lifts.filter { !$0.bodyweight }
                let exercise = weighted.contains { $0.name == state.exercise } ? state.exercise : (weighted.first?.name ?? state.exercise)
                kpis(data, p, sessions)
                InsightsCard(insights: Insights.forSport(.strength, data, p))
                if !lifts.isEmpty {
                    muscles(data, p, sessions)
                    if !weighted.isEmpty { estimatedMax(data, p, sessions, weighted, exercise) }
                    exercises(data, lifts, exercise)
                }
                table(data, sessions)
            }
        }
    }

    private func kpis(_ data: TrainingData, _ p: Period, _ sessions: [DashWorkout]) -> some View {
        func delta(_ f: @escaping ([DashWorkout]) -> Double?, _ kind: DeltaKind = .amount) -> Delta? {
            data.delta(f, sport: .strength, period: p, kind: kind, compare: state.compareOn)
        }
        let sets = { (ws: [DashWorkout]) in Stats.sum(ws) { $0.sets.map(Double.init) } }
        return KPIRow(items: [
            .init(label: "Sessions", value: String(sessions.count), delta: delta({ Double($0.count) }, .count)),
            .init(label: "Sets", value: Fmt.num(sets(sessions)), delta: delta { sets($0) }),
            .init(label: "Volume", value: Fmt.num(Stats.volume(sessions)), unit: "kg", delta: delta { Stats.volume($0) }),
            .init(label: "Time", value: Fmt.hm(Stats.seconds(sessions)), delta: delta { Stats.seconds($0) }),
        ])
    }

    /// A table of numbers: each cell is tinted by how many sets it holds.
    /// Per muscle group: the weekly sets of the last four complete weeks, and how that compares with the rule of thumb.
    private func volumeStatus(_ data: TrainingData, _ p: Period) -> some View {
        let fmt = data.fmt
        let rows = StrengthStats.muscles.map { m in (m, StrengthStats.setsPerWeek(data.log, muscle: m, period: p)) }
        let target = Fmt.num(StrengthStats.Volume.target), ceiling = Fmt.num(StrengthStats.Volume.ceiling)
        let days = p.start == p.end ? "\(Fmt.weekday(p.start)) \(fmt.date(p.start))" : "\(Fmt.weekday(p.start)) \(fmt.date(p.start)) to \(Fmt.weekday(p.end)) \(fmt.date(p.end))"
        let unit = p.key == .today ? "sets today" : p.key == .week ? "sets so far" : "sets a week"
        let reading: String = {
            switch p.key {
            case .today: return "Sets done today, \(days), held against a whole week. One day is rarely On track on its own."
            case .week:
                let left = 6 - DayMath.weekdayIndex(p.end)
                return "Sets so far this week, \(days). \(left == 0 ? "The week ends today." : "The week has \(Fmt.plural(left, "day")) to go, so Below or Low can still become On track.")"
            default: return "Average sets per week over \(days), the period chosen at the top right. A longer period changes more slowly and shows your habit."
            }
        }()
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10, alignment: .leading)], alignment: .leading, spacing: 10) {
                ForEach(rows, id: \.0) { muscle, perWeek in
                    let status = StrengthStats.Volume.of(perWeek)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(muscle).labelStyle()
                        HStack(spacing: 6) {
                            Image(systemName: symbol(status)).font(.system(size: 12, weight: .semibold)).foregroundStyle(color(status))
                            Text(status.rawValue).font(QVFont.text(14, .medium)).foregroundStyle(QV.ink)
                        }
                        Text("\(Fmt.num(perWeek, perWeek == perWeek.rounded() ? 0 : 1)) \(unit)").font(QVFont.text(12)).monospacedDigit().foregroundStyle(QV.muted)
                        Text(split(data, muscle, p)).font(QVFont.text(12)).monospacedDigit().foregroundStyle(QV.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(QV.raised, in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(muscle): \(status.rawValue), \(Fmt.num(perWeek, 1)) \(unit), \(split(data, muscle, p))")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(reading)
                Text("A set counts whole for the main muscle group of its exercise (direct) and half for a group that works along (secondary): a chest press also trains arms and shoulders, a row also arms.")
                Text("How to read it: On track is \(target) to \(ceiling) sets a week for a muscle group, Below is \(Fmt.num(StrengthStats.Volume.target / 2)) to \(target), Low is under \(Fmt.num(StrengthStats.Volume.target / 2)), High is over \(ceiling). A common rule of thumb for building muscle, not a personal target.")
            }
            .font(QVFont.text(12)).foregroundStyle(QV.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 18)
    }

    /// "8 direct, 6 secondary": the sets behind a tile, in the same unit as the tile (not yet halved).
    private func split(_ data: TrainingData, _ muscle: String, _ p: Period) -> String {
        let parts = StrengthStats.setParts(data.log, muscle: muscle, period: p)
        let days = Double(p.end - p.start + 1), scale = days <= 7 ? 1 : days / 7
        let show = { (n: Int) -> String in let v = Double(n) / scale; return Fmt.num(v, v == v.rounded() ? 0 : 1) }
        return "\(show(parts.direct)) direct, \(show(parts.secondary)) secondary"
    }

    private func symbol(_ status: StrengthStats.Volume) -> String {
        switch status {
        case .onTrack: "checkmark.circle"
        case .high: "arrow.up.circle"
        case .below: "arrow.down.circle"
        case .low, .none: "exclamationmark.triangle"
        }
    }

    private func color(_ status: StrengthStats.Volume) -> Color {
        switch status {
        case .onTrack: QV.ok
        case .high, .below: QV.muted
        case .low, .none: QV.warn
        }
    }

    /// One number in the grid of sets. On its own, so the compiler does not have to work it out inside the grid.
    private func setsCell(_ v: Double, top: Double, muscle: String, bucket b: Bucket) -> some View {
        let number: String = Fmt.num(v, v == v.rounded() ? 0 : 1)
        let strength: Double = v > 0 ? 0.06 + 0.4 * v / top : 0
        let help: String = "\(number) sets, \(muscle), \(b.longLabel)" + (b.partial ? " (partial)" : "")
        return Text(v > 0 ? number : "0")
            .font(QVFont.text(13, .medium)).monospacedDigit()
            .foregroundStyle(v > 0 ? QV.ink : QV.muted)
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 30)
            .background(RoundedRectangle(cornerRadius: 6).fill(Sport.strength.color.opacity(strength)))
            .overlay {
                if b.partial {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(QV.axis, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .help(help)
    }

    private func muscles(_ data: TrainingData, _ p: Period, _ sessions: [DashWorkout]) -> some View {
        let buckets = data.buckets(sessions, p, unit: p.unit).filter { $0.end >= p.start }
        let cell = { (b: Bucket, m: String) in StrengthStats.sets(b, muscle: m, period: p, asOf: data.asOf) }
        let top = max(1, buckets.flatMap { b in StrengthStats.muscles.map { cell(b, $0) } }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Sets per muscle group per week") {
                LegendText(text: p.unit == .month ? "Weekly average per month" : "Dashed: week not complete")
            }
            volumeStatus(data, p)
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .center, horizontalSpacing: 4, verticalSpacing: 4) {
                    GridRow {
                        Text("")
                        ForEach(buckets) { b in
                            Text(b.label).font(QVFont.text(12)).foregroundStyle(QV.muted).lineLimit(1).fixedSize()
                        }
                    }
                    ForEach(StrengthStats.muscles, id: \.self) { muscle in
                        GridRow {
                            Text(muscle).font(QVFont.text()).foregroundStyle(QV.ink).lineLimit(1).fixedSize().gridColumnAlignment(.leading).padding(.trailing, 12)
                            ForEach(buckets) { b in
                                setsCell(cell(b, muscle), top: top, muscle: muscle, bucket: b)
                            }
                        }
                    }
                }
                .frame(minWidth: max(0, width - 2 * QV.cardPadding))
            }
        }
        .card()
        .id("muscle")
    }

    private func estimatedMax(_ data: TrainingData, _ p: Period, _ sessions: [DashWorkout], _ lifts: [StrengthStats.Lift], _ exercise: String) -> some View {
        let fmt = data.fmt
        let done = sessions.filter { $0.estimatedMax(of: exercise) != nil }
        let records = Records.atTheTime(data.log.filter { $0.sport == .strength }, higherIsBetter: true) { $0.estimatedMax(of: exercise) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Estimated 1RM").font(QVFont.head(20)).foregroundStyle(QV.ink).accessibilityAddTraits(.isHeader)
                EstimateTag()
                Spacer(minLength: 0)
                ShapeLegend(kind: .diamond, text: "Record at the time", color: QV.ok)
                Picker("Exercise", selection: Binding(get: { exercise }, set: { state.exercise = $0 })) {
                    ForEach(lifts.map(\.name).sorted(), id: \.self) { Text($0).tag($0) }
                }
                .frame(width: 240)
            }
            .padding(.bottom, 14)
            WorkoutPanels(workouts: done, period: p, panels: [
                WorkoutPanel(title: "\(exercise), estimated 1RM in kg", color: Sport.strength.color, height: 220,
                             value: { $0.estimatedMax(of: exercise) }, format: { Fmt.num($0) }, steps: [1, 2, 5, 10, 20, 50], records: records),
            ]) { w in
                let e = w.exercises?.first { $0.name == exercise }
                return ["\(Fmt.num(e?.estimatedMax ?? 0, 1)) kg estimated\(records.contains(w.id) ? ", record" : "")",
                        e.map { "\($0.sets) × \($0.reps), \(Fmt.num($0.kg, 1)) kg" },
                        "\(Fmt.weekday(w.day)) \(fmt.date(w.day))"].compactMap { $0 }
            }
            Text("Calculated from weight and reps of the working sets with the Epley formula. Not a tested maximum.")
                .font(QVFont.text()).foregroundStyle(QV.muted).padding(.top, 10)
        }
        .card()
        .id("rm")
    }

    private func exercises(_ data: TrainingData, _ lifts: [StrengthStats.Lift], _ exercise: String) -> some View {
        let fmt = data.fmt
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Exercises") { LegendText(text: "Select a row to show it in the chart") }
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 0) {
                TableHead(titles: [("Exercise", false), ("Muscle group", false), ("Last performance", true), ("Date", true), ("Est. 1RM", true), ("Change in this period", true)])
                ForEach(lifts) { lift in
                    Rectangle().fill(QV.line).frame(height: 1).gridCellColumns(6)
                    GridRow {
                        Button { state.exercise = lift.name } label: {
                            HStack(spacing: 6) {
                                Text(lift.name).foregroundStyle(QV.ink)
                                if lift.name == exercise { Text("(in chart)").foregroundStyle(QV.muted) }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(lift.bodyweight)
                        .accessibilityHint(lift.bodyweight ? "" : "Shows this exercise in the chart")
                        VStack(alignment: .leading, spacing: 1) {
                            Text(lift.muscle).foregroundStyle(QV.muted)
                            if !lift.last.secondary.isEmpty {
                                Text("also \(lift.last.secondary.joined(separator: ", "))").font(QVFont.text(11)).foregroundStyle(QV.muted)
                            }
                        }
                        Text("\(lift.last.sets) × \(lift.last.reps), " + (lift.bodyweight ? "bodyweight" : "\(Fmt.plain(lift.last.kg)) kg")).foregroundStyle(QV.ink)
                        Text(fmt.date(lift.lastDay)).foregroundStyle(QV.muted)
                        if lift.bodyweight {
                            Text("No weight").foregroundStyle(QV.muted)
                        } else {
                            Text(Fmt.num(lift.last.estimatedMax, 1) + " kg").foregroundStyle(QV.ink)
                        }
                        if lift.bodyweight {
                            Text("")
                        } else if let change = lift.change {
                            Text((change > 0 ? "+" : change < 0 ? "−" : "") + Fmt.num(abs(change), 1) + " kg").foregroundStyle(QV.ink)
                        } else {
                            Text("Not enough data yet").foregroundStyle(QV.muted)
                        }
                    }
                    .font(QVFont.text()).monospacedDigit()
                    .padding(.vertical, 10)
                }
            }
        }
        .card()
        .id("lifts")
    }

    private func table(_ data: TrainingData, _ sessions: [DashWorkout]) -> some View {
        let columns: [WorkoutColumn] = [
            .date(data.fmt),
            WorkoutColumn(id: "title", title: "Session", wide: true, sort: { .text($0.title) }, text: { $0.title }),
            WorkoutColumn(id: "sets", title: "Sets", trailing: true, sort: { $0.sets.map { .number(Double($0)) } }, text: { $0.sets.map(String.init) }),
            WorkoutColumn(id: "vol", title: "Volume", trailing: true, sort: { $0.volumeKg.map { .number($0) } }, text: { $0.volumeKg.map { Fmt.num($0) + " kg" } }),
            .time, .heartRate,
        ]
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "All sessions") { Text(Fmt.plural(sessions.count, "session")).font(QVFont.text()).foregroundStyle(QV.muted) }
            WorkoutTable(columns: columns, workouts: sessions, limit: 8)
        }
        .card()
        .id("sess")
    }
}
