import Charts
import SwiftUI

/// What was eaten against the plan from Vitaplate: today, and the days before it. Read only:
/// logging food and changing the plan happen in Vitaplate. Same rules as Quantivita for Mac.
struct RDNutritionScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var days = 30
    @State private var showAllDays = false

    private static let shownDays = 7

    /// The logged days of the period, oldest first.
    private var visible: [VitaAppsData.FoodRow] {
        let start = DailyHealthRows.dayKey(Calendar.current.date(byAdding: .day, value: -(days - 1), to: .now) ?? .now)
        return model.foodDays.filter { $0.date >= start }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                if let plan = model.vitaApps?.foodPlan {
                    let visible = visible
                    RDCard {
                        RDSectionHeader(title: "Today")
                        RDFoodTargets(plan: plan, food: model.foodToday, showsCarbs: true)
                    }
                    RDSegmentedControl(options: [(value: 7, title: "7D"), (value: 30, title: "30D"), (value: 90, title: "90D")], selection: $days)
                    if visible.isEmpty {
                        RDCard { Text("Nothing logged in this period.").font(RDFont.caption()).foregroundStyle(RDColor.muted) }
                    } else {
                        energyCard(visible, plan)
                        daysCard(visible.reversed(), plan)
                    }
                }
                Text("Averages count only the days with a log. The maximum is the one of your current plan in Vitaplate, also for older days. These numbers are an estimate, not medical advice.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, RDSpacing.xs)
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle("Nutrition")
        .navigationBarTitleDisplayMode(.large)
        .task { await model.loadVitaApps() }
        .refreshable { await model.loadVitaApps() }
    }

    private func energyCard(_ visible: [VitaAppsData.FoodRow], _ plan: FoodPlan) -> some View {
        let onTrack = visible.filter { status($0, plan) == .onTrack }.count
        let protein = visible.compactMap(\.protein)
        return RDCard {
            RDSectionHeader(title: "Energy per day", trailing: "kcal")
            RDStatRow(tiles: [
                RDStatTile(value: RDFoodTargets.number(visible.map(\.kcal).reduce(0, +) / Double(visible.count)), label: "Average", valueSuffix: "kcal"),
                RDStatTile(value: protein.isEmpty ? "—" : RDFoodTargets.number(protein.reduce(0, +) / Double(protein.count)), label: "Avg protein", valueSuffix: "g"),
                RDStatTile(value: "\(onTrack)", label: "On track", valueSuffix: "of \(visible.count)"),
            ])
            Chart {
                ForEach(visible) { day in
                    if let date = Self.date(day.date) {
                        BarMark(x: .value("Day", date, unit: .day), y: .value("Energy", day.kcal))
                            .foregroundStyle(status(day, plan) == .over ? RDColor.warningText : RDColor.primaryText)
                    }
                }
                ForEach(planDays, id: \.self) { date in
                    LineMark(x: .value("Day", date, unit: .day), y: .value("Maximum", plan.maximum(weekday: Self.weekday(date))))
                        .interpolationMethod(.stepCenter)
                        .foregroundStyle(RDColor.muted)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
            .frame(height: 170)
            .accessibilityLabel("Energy per day against the maximum of your plan")
            Text("Dashed line is the maximum of the day. Orange days are over it.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }

    /// Every day of the period, so the line of the maximum also runs over days without a log.
    private var planDays: [Date] {
        let today = Calendar.current.startOfDay(for: .now)
        return (0..<days).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }
    }

    private func daysCard(_ newest: [VitaAppsData.FoodRow], _ plan: FoodPlan) -> some View {
        RDCard {
            RDSectionHeader(title: "Days", trailing: "\(newest.count) logged")
            ForEach(showAllDays ? newest : Array(newest.prefix(Self.shownDays))) { day in
                dayRow(day, plan)
                RDRowDivider()
            }
            if newest.count > Self.shownDays, !showAllDays {
                Button("Show all") { showAllDays = true }
                    .font(RDFont.bodyBold()).foregroundStyle(RDColor.primaryText)
            }
        }
    }

    private func dayRow(_ day: VitaAppsData.FoodRow, _ plan: FoodPlan) -> some View {
        let date = Self.date(day.date), status = status(day, plan)
        // Today is not over yet, so a low number says nothing.
        let isRunning = date.map(Calendar.current.isDateInToday) == true && status == .low
        let grams = [day.protein.map { "\(RDFoodTargets.number($0)) g protein" }, day.fat.map { "\(RDFoodTargets.number($0)) g fat" }].compactMap { $0 }
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(date?.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) ?? day.date).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                if !grams.isEmpty { Text(grams.joined(separator: " · ")).font(RDFont.caption()).foregroundStyle(RDColor.muted) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(RDFoodTargets.number(day.kcal)) of \(RDFoodTargets.number(maximum(day, plan))) kcal").font(RDFont.body()).foregroundStyle(RDColor.ink)
                Text(isRunning ? "So far" : status.rawValue).font(RDFont.captionBold())
                    .foregroundStyle(status == .over ? RDColor.warningText : status == .onTrack ? RDColor.success : RDColor.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func maximum(_ day: VitaAppsData.FoodRow, _ plan: FoodPlan) -> Double {
        plan.maximum(weekday: Self.date(day.date).map(Self.weekday) ?? 0)
    }

    private func status(_ day: VitaAppsData.FoodRow, _ plan: FoodPlan) -> FoodStatus {
        .of(kcal: day.kcal, maximum: maximum(day, plan))
    }

    static func date(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// 1 for Monday up to 7 for Sunday, as the plan counts.
    static func weekday(_ date: Date) -> Int { (Calendar.current.component(.weekday, from: date) + 5) % 7 + 1 }
}

/// Today's food against the plan: each value with what is left of its target. The bar is the
/// share of the target; the words say the same. On Today and on the nutrition screen.
struct RDFoodTargets: View {
    let plan: FoodPlan
    let food: VitaAppsData.FoodRow?
    var showsCarbs = false

    static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0))) }

    private var weekday: Int { RDNutritionScreen.weekday(.now) }

    var body: some View {
        VStack(alignment: .leading, spacing: RDSpacing.md) {
            Text("\(plan.isTrainingDay(weekday: weekday) ? "Training day" : "Rest day") · maximum \(Self.number(plan.maximum(weekday: weekday))) kcal")
                .font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
            row("Energy", food?.kcal ?? 0, "kcal", target: plan.maximum(weekday: weekday), isMaximum: true)
            if let protein = plan.proteinGrams { row("Protein", food?.protein ?? 0, "g", target: protein, isMaximum: false) }
            if showsCarbs, let carbs = plan.carbGrams(weekday: weekday) { row("Carbs", food?.carbs ?? 0, "g", target: carbs, isMaximum: true) }
            if let fat = plan.fatGrams { row("Fat", food?.fat ?? 0, "g", target: fat, isMaximum: true) }
        }
    }

    private func row(_ label: String, _ value: Double, _ unit: String, target: Double, isMaximum: Bool) -> some View {
        let left = (target - value).rounded()
        let rest = left >= 0
            ? "\(Self.number(left)) \(unit) \(isMaximum ? "left of" : "to go to") \(Self.number(target))"
            : "\(Self.number(-left)) \(unit) \(isMaximum ? "over" : "above") \(Self.number(target))"
        let isOver = isMaximum && left < 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(RDFont.body()).foregroundStyle(RDColor.ink)
                Text("\(Self.number(value)) \(unit)").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                Spacer(minLength: RDSpacing.sm)
                Text(rest).font(RDFont.caption()).foregroundStyle(isOver ? RDColor.warningText : RDColor.muted)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            ProgressView(value: min(max(value / max(target, 1), 0), 1))
                .tint(isOver ? RDColor.warningText : RDColor.primaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(Self.number(value)) \(unit). \(rest)")
    }
}
