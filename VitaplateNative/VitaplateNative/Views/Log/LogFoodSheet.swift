import SwiftData
import SwiftUI

/// Log food: pick the meal, search your foods, and add what you often eat with its last portion.
/// A food you eat often takes three taps from Today: + on the meal, + on the food, Add.
struct LogFoodSheet: View {
    let day: Date

    @Query private var slots: [MealSlot]
    @Query(sort: \Food.name) private var foods: [Food]
    @Query private var plans: [Plan]
    @Query private var dayEntries: [LogEntry]
    @Query private var history: [LogEntry]

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var chosenMeal: MealKind?
    @State private var search = ""
    @State private var picked: [Pick] = []
    @State private var path: [Route] = []

    private struct Pick: Equatable {
        let food: Food
        let amount: Double
    }

    private enum Route: Hashable {
        case portion(Food)
        case addOwn(AddYourOwnScreen.Tab)
    }

    init(day: Date, meal: MealKind?) {
        self.day = Calendar.current.startOfDay(for: day)
        _chosenMeal = State(initialValue: meal)
        _dayEntries = Query(filter: LogEntry.on(day))
        // Enough history to know what is usual, without reading every entry ever made.
        var recent = FetchDescriptor<LogEntry>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        recent.fetchLimit = 600
        _history = Query(recent)
    }

    private var meals: [MealKind] {
        MealRule.visible(enabled: Set(slots.filter(\.isEnabled).map(\.kind)), withFood: Set(dayEntries.map(\.meal)))
    }

    private var meal: MealKind {
        chosenMeal ?? MealRule.suggested(at: .now, among: meals)
    }

    private var summary: DaySummary {
        DayRule.summary(eaten: dayEntries.map(\.nutrients), plan: plans.plan(for: day)?.settings, weekday: Weekday(date: day))
    }

    private var pickedNutrients: Nutrients {
        picked.map { $0.food.nutrients(for: $0.amount) }.total()
    }

    /// The rows to show, each with the amount that a tap on + adds.
    private var rows: (title: String, items: [Pick]) {
        let query = search.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            let found = foods.filter { FoodSearch.matches(query: query, name: $0.name, brand: $0.brand) }
            return (String(localized: "Results"), found.map { Pick(food: $0, amount: lastAmount(of: $0) ?? $0.usualPortion) })
        }
        let byID = Dictionary(foods.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let logged = history.compactMap { entry in
            entry.foodID.map { FrequentFoods.Logged(foodID: $0, meal: entry.meal, amount: entry.amount, loggedAt: entry.createdAt) }
        }
        let often = FrequentFoods.suggestions(from: logged, meal: meal).compactMap { suggestion in
            byID[suggestion.foodID].map { Pick(food: $0, amount: suggestion.amount) }
        }
        if !often.isEmpty {
            return (String(localized: "Often at \(meal.title.lowercased())"), often)
        }
        let own = foods.sorted { ($0.isFavourite ? 0 : 1, $0.name) < ($1.isFavourite ? 0 : 1, $1.name) }
        return (String(localized: "Your foods"), own.prefix(30).map { Pick(food: $0, amount: lastAmount(of: $0) ?? $0.usualPortion) })
    }

    private func lastAmount(of food: Food) -> Double? {
        history.first { $0.foodID == food.id }?.amount
    }

    var body: some View {
        NavigationStack(path: $path) {
            VPDetailScreen(title: String(localized: "Log food")) {
                if meals.count > 1 {
                    VPSegment(
                        String(localized: "Meal"),
                        options: meals.map { .init(value: $0, title: $0.title) },
                        selection: Binding(get: { meal }, set: { chosenMeal = $0 })
                    )
                }
                VPSearchField(prompt: String(localized: "Search your foods"), text: $search)
                list
                HStack(spacing: VPSpacing.xs) {
                    Button(String(localized: "New food")) { path.append(.addOwn(.newFood)) }.buttonStyle(.vpSecondary)
                    Button(String(localized: "Only calories")) { path.append(.addOwn(.onlyCalories)) }.buttonStyle(.vpSecondary)
                }
                .padding(.top, VPSpacing.xs)
            } bar: {
                HStack(alignment: .firstTextBaseline) {
                    Text(picked.isEmpty
                        ? String(localized: "Nothing picked yet")
                        : picked.count == 1
                            ? String(localized: "1 item · \(vpKcal(pickedNutrients.kcal))")
                            : String(localized: "\(picked.count) items · \(vpKcal(pickedNutrients.kcal))"))
                        .vpText(.small, color: VPColor.inkMuted)
                    Spacer(minLength: VPSpacing.xs)
                    if let left = summary.adding(pickedNutrients).left, !picked.isEmpty {
                        Text(left >= 0
                            ? String(localized: "\(DisplayFormat.whole(left)) kcal left after this")
                            : String(localized: "\(DisplayFormat.whole(-left)) kcal over after this"))
                            .vpText(.bodyStrong)
                    }
                }
                Button(String(localized: "Add to \(meal.title.lowercased())")) { addPicked() }
                    .buttonStyle(.vpPrimary)
                    .disabled(picked.isEmpty)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case let .portion(food):
                    PortionScreen(food: food, day: day, meal: meal, lastAmount: lastAmount(of: food)) {
                        // The portion is logged. With other foods still picked, come back for those.
                        picked.removeAll { $0.food.id == food.id }
                        if picked.isEmpty { dismiss() } else { path.removeAll() }
                    }
                case let .addOwn(tab):
                    AddYourOwnScreen(tab: tab, day: day, meal: meal) { dismiss() }
                }
            }
        }
        .tint(VPColor.honeyText)
        .presentationCornerRadius(VPRadius.sheet)
        .presentationBackground(VPColor.ground)
    }

    @ViewBuilder
    private var list: some View {
        let rows = rows
        if rows.items.isEmpty {
            VPCard {
                VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                    Text(foods.isEmpty ? String(localized: "No foods yet") : String(localized: "No food found"))
                        .vpText(.bodyStrong)
                    Text(foods.isEmpty
                        ? String(localized: "Add your first food below, or log only the calories.")
                        : String(localized: "Check the spelling, or add it as a new food."))
                        .vpText(.small, color: VPColor.inkMuted)
                }
            }
        } else {
            VPSectionLabel(text: rows.title)
            VPCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.items.enumerated()), id: \.element.food.id) { index, item in
                        if index > 0 { VPLine().padding(.horizontal, VPSpacing.m) }
                        row(item)
                    }
                }
            }
        }
    }

    private func row(_ item: Pick) -> some View {
        let isPicked = picked.contains { $0.food.id == item.food.id }
        let detail = "\(item.food.unit.text(item.amount)) · \(vpKcal(item.food.nutrients(for: item.amount).kcal))"
        return HStack(spacing: VPSpacing.s) {
            Button { path.append(.portion(item.food)) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.food.name).vpText(.body).multilineTextAlignment(.leading)
                    Text(detail).vpText(.small, color: VPColor.inkMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.food.name), \(detail)")
            .accessibilityHint(String(localized: "Choose another amount"))
            VPIconButton(
                systemImage: isPicked ? "checkmark" : "plus",
                label: isPicked
                    ? String(localized: "Remove \(item.food.name) from the selection")
                    : String(localized: "Add \(item.food.name)"),
                kind: isPicked ? .honey : .raised
            ) {
                if isPicked {
                    picked.removeAll { $0.food.id == item.food.id }
                } else {
                    picked.append(item)
                }
            }
        }
        .padding(.horizontal, VPSpacing.m)
        .padding(.vertical, VPSpacing.s)
        .frame(minHeight: 64)
    }

    private func addPicked() {
        for item in picked {
            context.insert(LogEntry(food: item.food, amount: item.amount, day: day, meal: meal))
        }
        try? context.save()
        dismiss()
    }
}

extension LogEntry {
    /// Logs an amount of a food. The household name is kept when the amount is the usual portion.
    convenience init(food: Food, amount: Double, day: Date, meal: MealKind) {
        self.init(
            food: food, amount: amount, day: day, meal: meal,
            portionName: amount == food.usualPortion ? food.usualPortionName : ""
        )
    }
}
