import Charts
import SwiftUI

/// Energy and steps: today, per day in the period, and what the workouts added.
struct ActivityPage: View {
    @Environment(AppState.self) private var state
    @Environment(\.pageWidth) private var pageWidth
    var sample: Dashboard

    var body: some View {
        let data = sample.data, p = Period.make(state.periodKey, data: data)
        let s = ActivityStats.summary(sample.activityDays, workouts: data.log, period: p)
        Page(title: "Activity") {
            if sample.activityDays.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No activity yet").font(QVFont.head(20)).foregroundStyle(QV.ink)
                    Text("Steps and energy come from Apple Health, through Quantivita on your iPhone.")
                        .font(QVFont.text()).foregroundStyle(QV.muted).frame(maxWidth: 620, alignment: .leading)
                }
                .card()
            } else {
                today(data)
                if s.days.isEmpty {
                    EmptyPeriodCard(filtered: false)
                } else {
                    kpis(s, p)
                    energy(s, data.fmt, p)
                    steps(s, data.fmt, p)
                    sports(data, p, s)
                    table(s, data, p)
                }
                PageNote(text: "Active energy is what moving cost you, resting energy what your body uses anyway; together they are the total. Apple Watch estimates both. Eaten comes from Nutrition, and the balance is eaten minus total.")
            }
        }
    }

    private func eaten(_ day: Day) -> Double? { sample.foodDays.last { $0.day == day }?.kcal }
    private func workoutKcal(_ day: Day) -> Double { sample.data.log.filter { $0.day == day }.reduce(0) { $0 + ($1.energyKcal ?? 0) } }
    private func signed(_ v: Double) -> String { (v > 0 ? "+" : v < 0 ? "−" : "") + Fmt.num(abs(v)) }

    // MARK: Today

    private func today(_ data: TrainingData) -> some View {
        let day = data.today, a = sample.activityDays.last { $0.day == day }
        let ate = eaten(day), fromWorkouts = workoutKcal(day)
        let balance = ate.flatMap { e in a?.totalKcal.map { e - $0 } }
        let items: [(String, String, String, String)] = [
            ("Active energy", a?.activeKcal.map { Fmt.num($0) } ?? "No data", "kcal", fromWorkouts > 0 ? "\(Fmt.num(fromWorkouts)) kcal from workouts" : "No workout yet"),
            ("Resting energy", a?.restingKcal.map { Fmt.num($0) } ?? "No data", "kcal", "So far today"),
            ("Total burned", a?.totalKcal.map { Fmt.num($0) } ?? "No data", "kcal", "Active plus resting"),
            ("Steps", a?.steps.map { Fmt.num($0) } ?? "No data", "", ""),
            ("Eaten", ate.map { Fmt.num($0) } ?? "Not logged", "kcal", "From Nutrition"),
            ("Balance", balance.map(signed) ?? "No data", "kcal", balance.map { $0 > 0 ? "More eaten than burned so far" : "More burned than eaten so far" } ?? "Needs eaten and total"),
        ]
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Today") { LegendText(text: "The day is not over: these are the values so far") }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 22, alignment: .top), count: pageWidth < 900 ? 2 : 3), spacing: 18) {
                ForEach(items, id: \.0) { label, value, unit, note in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(label).labelStyle()
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(value).font(QVFont.head(26)).monospacedDigit().foregroundStyle(QV.ink)
                            if !unit.isEmpty, value.first?.isNumber == true || value.hasPrefix("+") || value.hasPrefix("−") {
                                Text(unit).font(QVFont.text()).foregroundStyle(QV.muted)
                            }
                        }
                        Text(note).font(QVFont.text(12)).foregroundStyle(QV.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(label): \(value) \(unit). \(note)")
                }
            }
        }
        .card()
        .id("today")
    }

    // MARK: Period

    private func kpis(_ s: ActivityStats.Summary, _ p: Period) -> some View {
        let compare = state.compareOn
        return KPIRow(items: [
            .init(label: "Avg active a day", value: s.active.map { Fmt.num($0) } ?? "No data", unit: s.active == nil ? "" : "kcal",
                  delta: compare ? ActivityStats.change(s.active, s.previousActive, unit: "kcal", previousLabel: p.previousLabel) : nil),
            .init(label: "Avg total a day", value: s.total.map { Fmt.num($0) } ?? "No data", unit: s.total == nil ? "" : "kcal",
                  delta: Delta(direction: nil, text: s.resting.map { "\(Fmt.num($0)) kcal of it resting" } ?? "Resting energy not sent yet")),
            .init(label: "Avg steps a day", value: s.steps.map { Fmt.num($0) } ?? "No data",
                  delta: compare ? ActivityStats.change(s.steps, s.previousSteps, unit: "steps", previousLabel: p.previousLabel) : nil),
            .init(label: "From workouts", value: s.workoutKcal > 0 ? Fmt.num(s.workoutKcal) : "No data", unit: s.workoutKcal > 0 ? "kcal" : "",
                  delta: Delta(direction: nil, text: s.workoutShare.map { "\(Fmt.num($0 * 100))% of your active energy" } ?? "")),
        ])
    }

    private func axisX(_ fmt: Fmt) -> some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 6)) { value in
            AxisValueLabel { if let day = value.as(Double.self) { Text(fmt.date(Int(day.rounded()))).font(QVFont.text(12)).foregroundStyle(QV.muted) } }
        }
    }

    private func axisY() -> some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(QV.grid)
            AxisValueLabel { if let v = value.as(Double.self) { Text(Fmt.num(v)).font(QVFont.text(12)).foregroundStyle(QV.muted) } }
        }
    }

    /// Resting energy below, active on top, one bar per day; a diamond where the eaten energy of that day is.
    private func energy(_ s: ActivityStats.Summary, _ fmt: Fmt, _ p: Period) -> some View {
        let first = max(p.start, s.days.first?.day ?? p.start)
        let food = s.days.compactMap { d in eaten(d.day).map { (d.day, $0) } }
        let top = max(s.days.map { ($0.restingKcal ?? 0) + ($0.activeKcal ?? 0) }.max() ?? 1, food.map(\.1).max() ?? 0) * 1.1
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Energy per day") {
                HStack(spacing: 16) {
                    SwatchLegend(color: QV.ink.opacity(0.3), text: "Resting")
                    SwatchLegend(color: QV.ink.opacity(0.8), text: "Active")
                    if !food.isEmpty { ShapeLegend(kind: .diamond, text: "Eaten", color: QV.muted) }
                    LegendText(text: "kcal")
                }
            }
            Chart {
                ForEach(s.days) { d in
                    let rest = d.restingKcal ?? 0
                    if rest > 0 {
                        RectangleMark(xStart: .value("From", Double(d.day) - 0.36), xEnd: .value("To", Double(d.day) + 0.36),
                                      yStart: .value("Zero", 0), yEnd: .value("Resting", rest))
                            .foregroundStyle(QV.ink.opacity(0.3))
                    }
                    if let active = d.activeKcal {
                        RectangleMark(xStart: .value("From", Double(d.day) - 0.36), xEnd: .value("To", Double(d.day) + 0.36),
                                      yStart: .value("Rest", rest), yEnd: .value("Total", rest + active))
                            .foregroundStyle(QV.ink.opacity(0.8))
                    }
                }
                ForEach(food, id: \.0) { day, kcal in
                    PointMark(x: .value("Day", Double(day)), y: .value("Eaten", kcal)).symbol(.diamond).symbolSize(40).foregroundStyle(QV.muted)
                }
            }
            .chartXScale(domain: Double(first - 1)...Double(p.end + 1))
            .chartYScale(domain: 0...top)
            .chartXAxis { axisX(fmt) }
            .chartYAxis { axisY() }
            .frame(height: 240)
            .accessibilityLabel("Energy per day: on average \(s.active.map { Fmt.num($0) } ?? "unknown") kcal active and \(s.resting.map { Fmt.num($0) } ?? "unknown") kcal resting")
        }
        .card()
        .id("energy")
    }

    private func steps(_ s: ActivityStats.Summary, _ fmt: Fmt, _ p: Period) -> some View {
        let first = max(p.start, s.days.first?.day ?? p.start)
        let days = s.days.filter { $0.steps != nil }
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Steps per day") {
                HStack(spacing: 16) {
                    if s.steps != nil { DashLegend(text: "Average of this period") }
                }
            }
            Chart {
                ForEach(days) { d in
                    RectangleMark(xStart: .value("From", Double(d.day) - 0.36), xEnd: .value("To", Double(d.day) + 0.36),
                                  yStart: .value("Zero", 0), yEnd: .value("Steps", d.steps ?? 0))
                        .foregroundStyle(QV.ink.opacity(0.55))
                }
                if let mean = s.steps {
                    RuleMark(y: .value("Average", mean)).foregroundStyle(QV.muted).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                }
            }
            .chartXScale(domain: Double(first - 1)...Double(p.end + 1))
            .chartXAxis { axisX(fmt) }
            .chartYAxis { axisY() }
            .frame(height: 180)
            .accessibilityLabel("Steps per day, average \(s.steps.map { Fmt.num($0) } ?? "unknown")")
        }
        .card()
        .id("steps")
    }

    /// What each sport added, with the energy per hour so sports of different length compare.
    @ViewBuilder private func sports(_ data: TrainingData, _ p: Period, _ s: ActivityStats.Summary) -> some View {
        let rows = ActivityStats.bySport(data.log, period: p)
        let top = rows.map(\.kcal).max() ?? 1
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                CardHeader(title: "Energy from workouts") { LegendText(text: "Active energy, by sport") }
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 12) {
                    ForEach(rows) { row in
                        GridRow {
                            HStack(spacing: 8) {
                                Image(systemName: row.sport.symbol).foregroundStyle(row.sport.color).frame(width: 20)
                                Text(row.sport.title).foregroundStyle(QV.ink)
                            }
                            GeometryReader { geo in
                                Capsule().fill(row.sport.color).frame(width: max(4, geo.size.width * row.kcal / top), height: 8)
                                    .frame(maxHeight: .infinity, alignment: .center)
                            }
                            .frame(minWidth: 120, maxWidth: .infinity)
                            Text("\(Fmt.num(row.kcal)) kcal").foregroundStyle(QV.ink).gridColumnAlignment(.trailing)
                            Text(Fmt.plural(row.sessions, "session")).gridColumnAlignment(.trailing)
                            Text(row.kcalPerHour.map { "\(Fmt.num($0)) kcal/h" } ?? "").gridColumnAlignment(.trailing)
                        }
                        .font(QVFont.text(13)).monospacedDigit().foregroundStyle(QV.muted)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .card()
            .id("sports")
        }
    }

    /// The newest days first.
    private func table(_ s: ActivityStats.Summary, _ data: TrainingData, _ p: Period) -> some View {
        let rows = Array(s.days.reversed().prefix(31)), fmt = data.fmt
        let num = { (v: Double?) in v.map { Fmt.num($0) } ?? "No data" }
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Days") {
                Text(rows.count < s.days.count ? "Newest \(rows.count) of \(Fmt.plural(s.days.count, "day"))" : Fmt.plural(s.days.count, "day"))
                    .font(QVFont.text()).foregroundStyle(QV.muted)
            }
            Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 9) {
                GridRow {
                    Text("Date").gridColumnAlignment(.leading)
                    Text("Active"); Text("Resting"); Text("Total"); Text("Workouts"); Text("Steps"); Text("Eaten"); Text("Balance")
                }
                .font(QVFont.text(12)).foregroundStyle(QV.muted)
                ForEach(rows) { d in
                    let ate = eaten(d.day), w = workoutKcal(d.day)
                    Divider().overlay(QV.grid)
                    GridRow {
                        Text("\(Fmt.weekday(d.day)) \(fmt.date(d.day))\(d.day == data.today ? ", so far" : "")").foregroundStyle(QV.ink)
                        Text(num(d.activeKcal)).foregroundStyle(QV.ink)
                        Text(num(d.restingKcal)); Text(num(d.totalKcal)).foregroundStyle(QV.ink)
                        Text(w > 0 ? Fmt.num(w) : "None"); Text(num(d.steps))
                        Text(ate.map { Fmt.num($0) } ?? "Not logged")
                        Text(ate.flatMap { e in d.totalKcal.map { signed(e - $0) } } ?? "No data")
                    }
                    .font(QVFont.text(13)).monospacedDigit().foregroundStyle(QV.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("Energy in kcal.").font(QVFont.text(12)).foregroundStyle(QV.muted).padding(.top, 12)
        }
        .card()
        .id("days")
    }
}

/// A legend entry with a small filled square.
private struct SwatchLegend: View {
    var color: Color
    var text: String

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(text).font(QVFont.text(13)).foregroundStyle(QV.muted)
        }
    }
}
