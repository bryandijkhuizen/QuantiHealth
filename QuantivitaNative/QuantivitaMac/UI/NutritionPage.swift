import Charts
import SwiftUI

/// What was eaten: today against the plan, and the days of the period.
struct NutritionPage: View {
    @Environment(AppState.self) private var state
    @Environment(\.pageWidth) private var pageWidth
    var sample: Dashboard

    var body: some View {
        let data = sample.data, p = Period.make(state.periodKey, data: data), plan = sample.foodPlan
        let s = NutritionStats.summary(sample.foodDays, period: p, plan: plan)
        Page(title: "Nutrition") {
            if sample.foodDays.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(sample.foodAvailable ? "No food logged yet" : "Nutrition is not on the server yet").font(QVFont.head(20)).foregroundStyle(QV.ink)
                    Text(sample.foodAvailable
                         ? "Log what you eat in Vitaplate, or in any app that writes nutrition to Apple Health. It shows up here per day."
                         : "Your Quantivita server does not send food to the Mac yet. What you logged in Vitaplate shows up here after the server is updated.")
                        .font(QVFont.text()).foregroundStyle(QV.muted).frame(maxWidth: 620, alignment: .leading)
                }
                .card()
            } else {
                today(data, plan)
                if s.days.isEmpty {
                    EmptyPeriodCard(filtered: false)
                } else {
                    kpis(s, p, plan)
                    energy(s, data.fmt, p, plan)
                    table(s, data.fmt, plan, today: data.today)
                }
                PageNote(text: "Averages count only the days with a log. \(plan == nil ? "There is no plan yet: make one in Vitaplate to see a maximum per day." : "The maximum is the one of your current plan in Vitaplate, also for older days.") These numbers are an estimate, not medical advice.")
            }
        }
    }

    // MARK: Today

    private func today(_ data: TrainingData, _ plan: FoodPlan?) -> some View {
        let day = data.today, food = sample.foodDays.last { $0.day == day }
        let maximum = plan?.maximum(on: day)
        let training = plan.map { $0.trainingExtra > 0 && $0.maximum(on: day) > $0.restDayMaximum } ?? false
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Today") {
                if let maximum { LegendText(text: "\(training ? "Training day" : "Rest day"), maximum \(Fmt.num(maximum)) kcal") }
            }
            if let food {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 22, alignment: .top), count: pageWidth < 900 ? 2 : 4), spacing: 18) {
                    meter("Energy", food.kcal, "kcal", target: maximum, isMaximum: true)
                    meter("Protein", food.protein, "g", target: plan?.proteinGrams, isMaximum: false)
                    meter("Carbs", food.carbs, "g", target: plan?.carbGrams(on: day), isMaximum: true)
                    meter("Fat", food.fat, "g", target: plan?.fatGrams, isMaximum: true)
                    if let water = food.waterMl { meter("Water", water, "ml", target: nil, isMaximum: false) }
                }
            } else {
                Text("Nothing logged today.").font(QVFont.text()).foregroundStyle(QV.muted)
            }
        }
        .card()
        .id("today")
    }

    /// One value with what is left of its target. The bar is the share of the target; the words say the same.
    private func meter(_ label: String, _ value: Double?, _ unit: String, target: Double?, isMaximum: Bool) -> some View {
        let share = value.flatMap { v in target.map { min(1, v / max($0, 1)) } }
        let over = value.flatMap { v in target.map { v > $0 } } ?? false
        let rest: String = {
            guard let value, let target else { return target == nil ? (label == "Water" ? "From Apple Health" : "No target") : "Not logged" }
            let left = (target - value).rounded()
            if left >= 0 { return "\(Fmt.num(left)) \(unit) \(isMaximum ? "left of" : "to go to") \(Fmt.num(target))" }
            return "\(Fmt.num(-left)) \(unit) \(isMaximum ? "over" : "above") \(Fmt.num(target))"
        }()
        return VStack(alignment: .leading, spacing: 6) {
            Text(label).labelStyle()
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value.map { Fmt.num($0) } ?? "No data").font(QVFont.head(26)).monospacedDigit().foregroundStyle(QV.ink)
                if value != nil { Text(unit).font(QVFont.text()).foregroundStyle(QV.muted) }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(QV.raised)
                    Capsule().fill(over && isMaximum ? QV.warn : QV.ink).frame(width: geo.size.width * (share ?? 0))
                }
            }
            .frame(height: 6)
            HStack(spacing: 5) {
                if over && isMaximum { Image(systemName: "exclamationmark.triangle").font(.system(size: 11, weight: .semibold)).foregroundStyle(QV.warn) }
                Text(rest).font(QVFont.text(12)).monospacedDigit().foregroundStyle(QV.muted)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value.map { "\(Fmt.num($0)) \(unit)" } ?? "not logged"). \(rest)")
    }

    // MARK: Period

    private func kpis(_ s: NutritionStats.Summary, _ p: Period, _ plan: FoodPlan?) -> some View {
        let grams = { (v: Double?, target: Double?) -> Delta? in
            guard let v, let target else { return nil }
            return Delta(direction: nil, text: v >= target ? "On track, target \(Fmt.num(target)) g" : "Below target of \(Fmt.num(target)) g")
        }
        var items: [KPIRow.Item] = [
            .init(label: "Avg energy a day", value: s.kcal.map { Fmt.num($0) } ?? "No data", unit: "kcal",
                  delta: state.compare ? NutritionStats.change(s, previousLabel: p.previousLabel) : nil),
            .init(label: "Avg protein", value: s.protein.map { Fmt.num($0) } ?? "No data", unit: s.protein == nil ? "" : "g", delta: grams(s.protein, plan?.proteinGrams)),
            .init(label: "Days logged", value: String(s.days.count), delta: Delta(direction: nil, text: "of \(Fmt.plural(max(s.daysInPeriod, s.days.count), "day"))")),
        ]
        if let onTrack = s.onTrack {
            items.append(.init(label: "On track", value: String(onTrack), delta: Delta(direction: nil, text: "of \(Fmt.plural(s.days.count, "logged day"))")))
        }
        return KPIRow(items: items)
    }

    /// One bar per logged day; a day without a log stays empty. The stepped line is the maximum of that day.
    private func energy(_ s: NutritionStats.Summary, _ fmt: Fmt, _ p: Period, _ plan: FoodPlan?) -> some View {
        let first = max(p.start, s.days.first?.day ?? p.start)
        let top = max(s.days.map(\.kcal).max() ?? 1, plan.map { $0.restDayMaximum + $0.trainingExtra } ?? 0) * 1.1
        let status = { (d: FoodDay) in plan.map { NutritionStats.Status.of(kcal: d.kcal, maximum: $0.maximum(on: d.day)) } }
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Energy per day") {
                HStack(spacing: 16) {
                    if plan != nil {
                        DashLegend(text: "Maximum of the day")
                        ShapeLegend(kind: .diamond, text: "Over the maximum", color: QV.warn)
                    }
                    LegendText(text: "kcal")
                }
            }
            Chart {
                ForEach(s.days) { d in
                    RectangleMark(xStart: .value("From", Double(d.day) - 0.36), xEnd: .value("To", Double(d.day) + 0.36),
                                  yStart: .value("Zero", 0), yEnd: .value("Energy", d.kcal))
                        .foregroundStyle(QV.ink.opacity(0.55))
                    if status(d) == .over {
                        PointMark(x: .value("Day", Double(d.day)), y: .value("Energy", d.kcal + top * 0.035))
                            .symbol(.diamond).symbolSize(34).foregroundStyle(QV.warn)
                    }
                }
                if let plan {
                    ForEach(Array(first...p.end), id: \.self) { day in
                        LineMark(x: .value("Day", Double(day)), y: .value("Maximum", plan.maximum(on: day)), series: .value("Line", "max"))
                            .interpolationMethod(.stepCenter)
                            .foregroundStyle(QV.muted).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    }
                }
            }
            .chartXScale(domain: Double(first - 1)...Double(p.end + 1))
            .chartYScale(domain: 0...top)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { value in
                    AxisValueLabel { if let day = value.as(Double.self) { Text(fmt.date(Int(day.rounded()))).font(QVFont.text(12)).foregroundStyle(QV.muted) } }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(QV.grid)
                    AxisValueLabel { if let v = value.as(Double.self) { Text(Fmt.num(v)).font(QVFont.text(12)).foregroundStyle(QV.muted) } }
                }
            }
            .frame(height: 230)
            .accessibilityLabel("Energy per day, average \(s.kcal.map { Fmt.num($0) } ?? "unknown") kcal over \(Fmt.plural(s.days.count, "logged day"))")
        }
        .card()
        .id("energy")
    }

    /// The newest days first, with the status in words.
    private func table(_ s: NutritionStats.Summary, _ fmt: Fmt, _ plan: FoodPlan?, today: Day) -> some View {
        let rows = Array(s.days.reversed().prefix(31))
        let cell = { (v: Double?, unit: String) in v.map { "\(Fmt.num($0)) \(unit)" } ?? "Not logged" }
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Days") {
                Text(rows.count < s.days.count ? "Newest \(rows.count) of \(Fmt.plural(s.days.count, "logged day"))" : Fmt.plural(s.days.count, "logged day"))
                    .font(QVFont.text()).foregroundStyle(QV.muted)
            }
            Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 9) {
                GridRow {
                    Text("Date").gridColumnAlignment(.leading)
                    Text("Energy"); if plan != nil { Text("Maximum"); Text("Status").gridColumnAlignment(.leading) }
                    Text("Protein"); Text("Carbs"); Text("Fat")
                }
                .font(QVFont.text(12)).foregroundStyle(QV.muted)
                ForEach(rows) { d in
                    Divider().overlay(QV.grid)
                    GridRow {
                        Text("\(Fmt.weekday(d.day)) \(fmt.date(d.day))").foregroundStyle(QV.ink)
                        Text("\(Fmt.num(d.kcal)) kcal").foregroundStyle(QV.ink)
                        if let plan {
                            let status = NutritionStats.Status.of(kcal: d.kcal, maximum: plan.maximum(on: d.day))
                            Text(Fmt.num(plan.maximum(on: d.day)))
                            if d.day == today, status == .low {
                                Text("So far").foregroundStyle(QV.muted)
                            } else {
                            HStack(spacing: 5) {
                                Image(systemName: status == .onTrack ? "checkmark.circle" : status == .over ? "exclamationmark.triangle" : "arrow.down.circle")
                                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(status == .onTrack ? QV.ok : status == .over ? QV.warn : QV.muted)
                                Text(status.rawValue).foregroundStyle(QV.ink)
                            }
                            }
                        }
                        Text(cell(d.protein, "g")); Text(cell(d.carbs, "g")); Text(cell(d.fat, "g"))
                    }
                    .font(QVFont.text(13)).monospacedDigit().foregroundStyle(QV.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .card()
        .id("days")
    }
}
