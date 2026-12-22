import SwiftData
import SwiftUI

/// Portion: choose the amount of a food, see what it does to the day, and add it.
/// The same screen changes or removes something that was already logged.
struct PortionScreen: View {
    private enum Mode {
        case add(Food)
        case edit(LogEntry)
    }

    private let mode: Mode
    private let day: Date
    private let name: String
    private let unit: FoodUnit
    private let per100: Nutrients
    private let presets: [PortionPresets.Preset]
    private let onDone: () -> Void

    @State private var amount: Double
    @State private var meal: MealKind

    @Query private var dayEntries: [LogEntry]
    @Query private var plans: [Plan]
    @Query private var slots: [MealSlot]
    @Environment(\.modelContext) private var context

    /// Adds a food to a meal.
    init(food: Food, day: Date, meal: MealKind, lastAmount: Double?, onDone: @escaping () -> Void) {
        mode = .add(food)
        self.day = day
        name = food.name
        unit = food.unit
        per100 = food.per100
        presets = PortionPresets.presets(usualPortion: food.usualPortion, usualPortionName: food.usualPortionName, lastAmount: lastAmount)
        self.onDone = onDone
        _amount = State(initialValue: lastAmount ?? food.usualPortion)
        _meal = State(initialValue: meal)
        _dayEntries = Query(filter: LogEntry.on(day))
    }

    /// Changes an entry. It works from the values stored in the entry, not from the food as it is now.
    init(entry: LogEntry, onDone: @escaping () -> Void) {
        mode = .edit(entry)
        day = entry.day
        name = entry.name
        unit = entry.unit
        per100 = entry.amount > 0 ? entry.nutrients.scaled(by: 100 / entry.amount) : entry.nutrients
        presets = PortionPresets.presets(usualPortion: 0, usualPortionName: "", lastAmount: entry.amount)
        self.onDone = onDone
        _amount = State(initialValue: entry.amount)
        _meal = State(initialValue: entry.meal)
        _dayEntries = Query(filter: LogEntry.on(entry.day))
    }

    private var portion: Nutrients { PortionRule.nutrients(per100: per100, amount: amount) }

    /// The day without the entry that is being changed.
    private var before: DaySummary {
        let others = dayEntries.filter { entry in
            if case let .edit(editing) = mode { return entry.id != editing.id }
            return true
        }
        return DayRule.summary(eaten: others.map(\.nutrients), plan: plans.plan(for: day)?.settings, weekday: Weekday(date: day))
    }

    private var meals: [MealKind] {
        MealRule.visible(enabled: Set(slots.filter(\.isEnabled).map(\.kind)), withFood: Set(dayEntries.map(\.meal)).union([meal]))
    }

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    var body: some View {
        VPDetailScreen(title: String(localized: "Portion")) {
            header
            amountCard
            VPCard {
                VStack(alignment: .leading, spacing: VPSpacing.m) {
                    VPNutrientsRow(nutrients: portion)
                    if portion.saturatedFat != nil || portion.fibre != nil || portion.salt != nil {
                        VPLine()
                        HStack(spacing: VPSpacing.xs) {
                            extra(String(localized: "Saturated"), portion.saturatedFat.map { DisplayFormat.oneDecimal($0) })
                            extra(String(localized: "Fibre"), portion.fibre.map { DisplayFormat.whole($0) })
                            extra(String(localized: "Salt"), portion.salt.map { DisplayFormat.oneDecimal($0) })
                        }
                    }
                }
            }
            afterThisCard
            mealRow
            if isEditing {
                Button(String(localized: "Remove from this day"), action: remove).buttonStyle(.vpQuiet)
            }
        } bar: {
            Button(isEditing
                ? String(localized: "Save · \(vpKcal(portion.kcal))")
                : String(localized: "Add to \(meal.title.lowercased()) · \(vpKcal(portion.kcal))"), action: save)
                .buttonStyle(.vpPrimary)
                .disabled(amount <= 0)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: VPSpacing.s) {
            VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                Text(name).vpText(.metricMedium).accessibilityAddTraits(.isHeader)
                Text(sourceLine).vpText(.small, color: VPColor.inkMuted)
            }
            Spacer(minLength: 0)
            if case let .add(food) = mode {
                VPIconButton(
                    systemImage: food.isFavourite ? "star.fill" : "star",
                    label: food.isFavourite ? String(localized: "Remove from favourites") : String(localized: "Save as favourite"),
                    tint: food.isFavourite ? VPColor.honeyText : nil
                ) {
                    food.isFavourite.toggle()
                }
            }
        }
        .padding(.horizontal, VPSpacing.xxs)
        .padding(.bottom, VPSpacing.xs)
    }

    private var sourceLine: String {
        let base = String(localized: "\(DisplayFormat.whole(per100.kcal)) kcal per 100 \(unit.rawValue)")
        guard case let .add(food) = mode else { return base }
        if food.source == .openFoodFacts { return "\(base) · Open Food Facts" }
        return food.brand.isEmpty ? base : "\(base) · \(food.brand)"
    }

    private var amountCard: some View {
        VPCard {
            VStack(spacing: VPSpacing.m) {
                VPNumberInput(
                    label: String(localized: "Amount"), value: $amount, range: 1...5000,
                    step: 5, decimals: 1, unit: unit.rawValue
                )
                Text(String(localized: "Tap the number to type an amount")).vpText(.small, color: VPColor.inkMuted)
                if presets.count > 1 {
                    VPSegment(
                        String(localized: "Fixed amounts"),
                        options: presets.map { preset in
                            .init(
                                value: preset.amount,
                                title: preset.name.isEmpty ? unit.text(preset.amount) : "\(preset.name) · \(unit.text(preset.amount))"
                            )
                        },
                        selection: Binding<Double?>(
                            get: { presets.contains { $0.amount == amount } ? amount : nil },
                            set: { if let value = $0 { amount = value } }
                        )
                    )
                }
            }
        }
    }

    private func extra(_ title: String, _ value: String?) -> some View {
        (Text(title + " ").foregroundStyle(VPColor.inkMuted)
            + Text(value.map { "\($0) g" } ?? "–").foregroundStyle(VPColor.ink))
            .font(VPTextStyle.small.font)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var afterThisCard: some View {
        let after = before.adding(portion)
        return VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.s) {
                HStack(alignment: .firstTextBaseline, spacing: VPSpacing.xxs) {
                    Text(String(localized: "Your day after this")).vpText(.bodyStrong)
                    Spacer(minLength: VPSpacing.xs)
                    if let left = after.left {
                        Text(DisplayFormat.whole(abs(left))).vpText(.cardTitle)
                        Text(left >= 0 ? String(localized: "kcal left") : String(localized: "kcal over"))
                            .vpText(.small, color: VPColor.inkMuted)
                    } else {
                        Text(DisplayFormat.whole(after.eaten.kcal)).vpText(.cardTitle)
                        Text(String(localized: "kcal eaten")).vpText(.small, color: VPColor.inkMuted)
                    }
                }
                if let maximum = after.maximum {
                    VPBar(
                        value: before.eaten.kcal, total: maximum, added: portion.kcal,
                        label: String(localized: "Your day after this"),
                        valueText: String(localized: "\(DisplayFormat.whole(before.eaten.kcal)) eaten, this portion \(DisplayFormat.whole(portion.kcal)), maximum \(DisplayFormat.whole(maximum)) kilocalories")
                    )
                }
                HStack(spacing: VPSpacing.m) {
                    legend(String(localized: "Eaten \(DisplayFormat.whole(before.eaten.kcal))"), opacity: 1)
                    legend(String(localized: "This portion \(DisplayFormat.whole(portion.kcal))"), opacity: 0.45)
                }
                if let target = after.targets?.protein {
                    let toGo = target - after.eaten.protein
                    Text(toGo >= 0.5
                        ? String(localized: "\(DisplayFormat.whole(toGo)) g protein to go for today.")
                        : String(localized: "Protein for today is covered."))
                        .vpText(.small, color: VPColor.inkMuted)
                }
            }
        }
    }

    private func legend(_ text: String, opacity: Double) -> some View {
        HStack(spacing: VPSpacing.xs) {
            Circle().fill(VPColor.honeyData.opacity(opacity)).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(text).vpText(.small)
        }
    }

    private var mealRow: some View {
        Menu {
            ForEach(meals, id: \.self) { option in
                Button(option.title) { meal = option }
            }
        } label: {
            VPCard(padding: VPSpacing.m) {
                HStack {
                    Text(String(localized: "Meal")).vpText(.body)
                    Spacer()
                    Text(meal.title).vpText(.bodyStrong)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(VPColor.inkMuted)
                }
                .frame(minHeight: 24)
            }
        }
        .accessibilityLabel(String(localized: "Meal"))
        .accessibilityValue(meal.title)
    }

    private func save() {
        switch mode {
        case let .add(food):
            context.insert(LogEntry(food: food, amount: amount, day: day, meal: meal))
        case let .edit(entry):
            if entry.amount != amount { entry.portionName = "" }
            entry.amount = amount
            entry.nutrients = portion
            entry.meal = meal
        }
        try? context.save()
        onDone()
    }

    private func remove() {
        if case let .edit(entry) = mode {
            context.delete(entry)
            try? context.save()
        }
        onDone()
    }
}

/// Opens the right editor for something that was logged: a portion, or calories only.
struct EntryEditor: View {
    let entry: LogEntry
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if entry.isEstimate {
                    AddYourOwnScreen(editing: entry) { dismiss() }
                } else {
                    PortionScreen(entry: entry) { dismiss() }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
            }
        }
        .tint(VPColor.honeyText)
        .presentationCornerRadius(VPRadius.sheet)
        .presentationBackground(VPColor.ground)
    }
}
