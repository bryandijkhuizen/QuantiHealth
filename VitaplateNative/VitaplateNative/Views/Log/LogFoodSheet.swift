import SwiftData
import SwiftUI

/// Log food: pick the meal, search or scan a product, and add what you often eat with its last portion.
/// A food you eat often takes three taps from Today: + on the meal, + on the food, Add.
struct LogFoodSheet: View {
    let day: Date

    @Query private var slots: [MealSlot]
    @Query(sort: \Food.name) private var foods: [Food]
    @Query(sort: \Recipe.name) private var recipes: [Recipe]
    @Query(sort: \SavedMeal.name) private var savedMeals: [SavedMeal]
    @Query private var plans: [Plan]
    @Query private var dayEntries: [LogEntry]
    @Query private var history: [LogEntry]

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.foodDatabase) private var database

    @State private var chosenMeal: MealKind?
    @State private var search = ""
    @State private var picked: [Pick] = []
    @State private var path: [Route] = []
    @State private var online = Online.idle
    /// Meals that already got yesterday's copy in this sheet.
    @State private var copied: Set<MealKind> = []

    /// Where the search in Open Food Facts stands. It only starts when asked, never per keystroke.
    private enum Online: Equatable {
        case idle
        case searching
        case found([DatabaseFood])
        case failed(FoodDatabaseError)
    }

    /// Something that + adds: a food with an amount, one serving of a recipe, or a whole saved meal.
    private struct Pick: Identifiable {
        enum Source {
            case food(Food)
            case recipe(Recipe)
            case meal(SavedMeal)
        }

        let source: Source
        /// Amount of the food. Not used for a recipe or a meal.
        let amount: Double

        init(food: Food, amount: Double) {
            source = .food(food)
            self.amount = amount
        }

        init(_ source: Source) {
            self.source = source
            amount = 0
        }

        var food: Food? { if case let .food(food) = source { food } else { nil } }

        var id: UUID {
            switch source {
            case let .food(food): food.id
            case let .recipe(recipe): recipe.id
            case let .meal(meal): meal.id
            }
        }

        var name: String {
            switch source {
            case let .food(food): food.name
            case let .recipe(recipe): recipe.name
            case let .meal(meal): meal.name
            }
        }

        var nutrients: Nutrients {
            switch source {
            case let .food(food): food.nutrients(for: amount)
            case let .recipe(recipe): recipe.perServing
            case let .meal(meal): meal.total
            }
        }

        var detail: String {
            let energy = vpKcal(nutrients.kcal)
            switch source {
            case let .food(food): return "\(food.unit.text(amount)) · \(energy)"
            case .recipe: return String(localized: "Recipe, 1 serving · \(energy)")
            case let .meal(meal): return "\(meal.summary) · \(energy)"
            }
        }

        func entries(day: Date, meal: MealKind) -> [LogEntry] {
            switch source {
            case let .food(food): [LogEntry(food: food, amount: amount, day: day, meal: meal)]
            case let .recipe(recipe): [LogEntry(recipe: recipe, day: day, meal: meal)]
            case let .meal(saved): saved.entries(day: day, meal: meal)
            }
        }
    }

    private enum Route: Hashable {
        case portion(Food)
        case addOwn(AddYourOwnScreen.Tab, barcode: String?, prefill: DatabaseFood?)
        case scan
        case unknown(String, UnknownBarcodeScreen.Reason)
        case link(String)
        case recipe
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
        picked.map(\.nutrients).total()
    }

    /// The rows to show, each with the amount that a tap on + adds.
    private var rows: (title: String, items: [Pick]) {
        if !query.isEmpty {
            let found = foods.filter { FoodSearch.matches(query: query, name: $0.name, brand: $0.brand) }
            let sets = savedMeals.filter { FoodSearch.matches(query: query, name: $0.name, brand: "") }.map { Pick(.meal($0)) }
                + recipes.filter { FoodSearch.matches(query: query, name: $0.name, brand: "") }.map { Pick(.recipe($0)) }
            return (String(localized: "Results"), sets + found.map { Pick(food: $0, amount: lastAmount(of: $0) ?? $0.usualPortion) })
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
        return (
            String(localized: "Your foods"),
            savedMeals.map { Pick(.meal($0)) } + recipes.map { Pick(.recipe($0)) }
                + own.prefix(30).map { Pick(food: $0, amount: lastAmount(of: $0) ?? $0.usualPortion) }
        )
    }

    /// What was logged at this meal the day before.
    private var dayBefore: [LogEntry] {
        guard let before = Calendar.current.date(byAdding: .day, value: -1, to: day) else { return [] }
        return history.filter { $0.day == before && $0.meal == meal }.sorted { $0.createdAt < $1.createdAt }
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
                HStack(spacing: VPSpacing.xs) {
                    VPSearchField(prompt: String(localized: "Search food or brand"), text: $search) { searchOnline() }
                    Button { path.append(.scan) } label: {
                        Image(systemName: "barcode.viewfinder")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(VPColor.ink)
                            .frame(width: VPSize.buttonHeight, height: VPSize.buttonHeight)
                            .background(VPColor.surfaceRaised, in: RoundedRectangle(cornerRadius: VPRadius.button, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Scan barcode"))
                }
                sameAsYesterday
                list
                onlineResults
                HStack(spacing: VPSpacing.xs) {
                    Button(String(localized: "New food")) { path.append(.addOwn(.newFood, barcode: nil, prefill: nil)) }.buttonStyle(.vpSecondary)
                    Button(String(localized: "New recipe")) { path.append(.recipe) }.buttonStyle(.vpSecondary)
                    Button(String(localized: "Only calories")) { path.append(.addOwn(.onlyCalories, barcode: nil, prefill: nil)) }.buttonStyle(.vpSecondary)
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
                        picked.removeAll { $0.id == food.id }
                        if picked.isEmpty { dismiss() } else { path.removeAll() }
                    }
                case let .addOwn(tab, barcode, prefill):
                    AddYourOwnScreen(tab: tab, day: day, meal: meal, barcode: barcode, prefill: prefill) { dismiss() }
                case .scan:
                    ScanScreen { await lookUp($0) }
                case let .unknown(code, reason):
                    UnknownBarcodeScreen(
                        code: code, reason: reason,
                        onCreate: { path.append(.addOwn(.newFood, barcode: code, prefill: nil)) },
                        onLink: { path.append(.link(code)) },
                        onCalories: { path.append(.addOwn(.onlyCalories, barcode: nil, prefill: nil)) },
                        onScanAgain: { path = [.scan] },
                        onRetry: { await lookUp(code) }
                    )
                case let .link(code):
                    LinkFoodScreen(code: code) { path = [.portion($0)] }
                case .recipe:
                    RecipeScreen(day: day, meal: meal) { logged in
                        if logged && picked.isEmpty { dismiss() } else { path.removeAll() }
                    }
                }
            }
            .onChange(of: search) { online = .idle }
        }
        .tint(VPColor.honeyText)
        .presentationCornerRadius(VPRadius.sheet)
        .presentationBackground(VPColor.ground)
    }

    /// 'Same as yesterday': the whole meal of the day before, added in one tap.
    @ViewBuilder
    private var sameAsYesterday: some View {
        let entries = dayBefore
        if query.isEmpty, !entries.isEmpty, !copied.contains(meal) {
            let count = entries.count == 1 ? String(localized: "1 item") : String(localized: "\(entries.count) items")
            let detail = "\(meal.title) · \(count) · \(vpKcal(entries.map(\.nutrients).total().kcal))"
            VPCard {
                HStack(spacing: VPSpacing.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Calendar.current.isDateInToday(day)
                            ? String(localized: "Same as yesterday")
                            : String(localized: "Same as the day before"))
                            .vpText(.bodyStrong)
                        Text(detail).vpText(.small, color: VPColor.inkMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    Button(String(localized: "Add all")) {
                        for entry in entries { context.insert(entry.copy(to: day, meal: meal)) }
                        try? context.save()
                        if picked.isEmpty { dismiss() } else { copied.insert(meal) }
                    }
                    .buttonStyle(.vpSecondaryCompact)
                    .accessibilityHint(String(localized: "Adds all of it to \(meal.title.lowercased())"))
                }
            }
        }
    }

    @ViewBuilder
    private var list: some View {
        let rows = rows
        if rows.items.isEmpty {
            VPCard {
                VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                    Text(query.isEmpty ? String(localized: "No foods yet") : String(localized: "Not in your foods"))
                        .vpText(.bodyStrong)
                    Text(query.isEmpty
                        ? String(localized: "Search or scan a product, or add your own below.")
                        : String(localized: "Search Open Food Facts, or add it as a new food below."))
                        .vpText(.small, color: VPColor.inkMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            VPSectionLabel(text: rows.title)
            VPCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { VPLine().padding(.horizontal, VPSpacing.m) }
                        row(item)
                    }
                }
            }
        }
    }

    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    /// Products from Open Food Facts, under your own foods.
    @ViewBuilder
    private var onlineResults: some View {
        switch online {
        case .idle:
            if query.count >= 2 {
                Button { searchOnline() } label: {
                    Label(String(localized: "Search Open Food Facts"), systemImage: "magnifyingglass")
                }
                .buttonStyle(.vpSecondary)
            }
        case .searching:
            HStack(spacing: VPSpacing.xs) {
                ProgressView().tint(VPColor.inkMuted)
                Text(String(localized: "Searching Open Food Facts")).vpText(.small, color: VPColor.inkMuted)
            }
            .frame(maxWidth: .infinity, minHeight: VPSize.buttonHeight)
        case let .failed(error):
            VPNotice(title: failureTitle(error), message: String(localized: "You can still add it as a new food, or log only the calories."))
            Button(String(localized: "Try again")) { searchOnline() }.buttonStyle(.vpSecondary)
        case let .found(items):
            VPSectionLabel(text: String(localized: "From Open Food Facts"))
            if items.isEmpty {
                VPCard {
                    VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                        Text(String(localized: "Nothing found for \(query)")).vpText(.bodyStrong)
                        Text(String(localized: "Try fewer words or the brand, scan the barcode, or add it as a new food."))
                            .vpText(.small, color: VPColor.inkMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VPCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { VPLine().padding(.horizontal, VPSpacing.m) }
                            onlineRow(item)
                        }
                    }
                }
                Text("Product data from [Open Food Facts](https://world.openfoodfacts.org), under the Open Database License. Check the label if something looks off.")
                    .vpText(.small, color: VPColor.inkMuted)
                    .padding(.horizontal, VPSpacing.xxs)
            }
        }
    }

    private func failureTitle(_ error: FoodDatabaseError) -> String {
        switch error {
        case .offline: String(localized: "No connection.")
        case .busy: String(localized: "Too many searches in a minute. Wait a moment.")
        case .unavailable: String(localized: "Open Food Facts does not answer.")
        }
    }

    private func onlineRow(_ item: DatabaseFood) -> some View {
        let energy = String(localized: "\(DisplayFormat.whole(item.kcal ?? 0)) kcal per 100 \(item.unit.rawValue)")
        let detail = item.brand.isEmpty ? energy : "\(item.brand) · \(energy)"
        return Button { open(item) } label: {
            HStack(spacing: VPSpacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).vpText(.body).multilineTextAlignment(.leading)
                    Text(detail).vpText(.small, color: VPColor.inkMuted).multilineTextAlignment(.leading)
                }
                Spacer(minLength: VPSpacing.xs)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(VPColor.inkMuted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, VPSpacing.m)
            .padding(.vertical, VPSpacing.s)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.name), \(detail)")
    }

    private func searchOnline() {
        let asked = query
        guard asked.count >= 2, online != .searching else { return }
        online = .searching
        Task {
            let result: Online
            do {
                let own = foods.flatMap(\.barcodes)
                // What is already in your foods is shown above, not twice.
                result = .found(try await database.search(asked).filter { item in !own.contains { Barcode.same($0, item.code) } })
            } catch {
                result = .failed(error as? FoodDatabaseError ?? .unavailable)
            }
            if asked == query { online = result }
        }
    }

    /// Opens a database product: Portion when it is complete, otherwise the form to fill in what is missing.
    private func open(_ item: DatabaseFood, replacing: Bool = false) {
        let route: Route = context.food(for: item).map { .portion($0) }
            ?? .addOwn(.newFood, barcode: item.code, prefill: item)
        if replacing { path = [route] } else { path.append(route) }
    }

    /// A scanned or typed code: your own foods first, then Open Food Facts.
    private func lookUp(_ code: String) async {
        let outcome = await BarcodeLookup.resolve(code, own: foods.map { ($0.id, $0.barcodes) }, database: database)
        switch outcome {
        case let .own(id):
            if let food = foods.first(where: { $0.id == id }) { path = [.portion(food)] }
        case let .found(item):
            open(item, replacing: true)
        case .unknown:
            path = [.unknown(code, .notFound)]
        case let .unreachable(error):
            switch error {
            case .offline: path = [.unknown(code, .offline)]
            case .busy: path = [.unknown(code, .busy)]
            case .unavailable: path = [.unknown(code, .unavailable)]
            }
        }
    }

    private func row(_ item: Pick) -> some View {
        let isPicked = picked.contains { $0.id == item.id }
        func toggle() {
            if isPicked {
                picked.removeAll { $0.id == item.id }
            } else {
                picked.append(item)
            }
        }
        return HStack(spacing: VPSpacing.s) {
            // A food opens Portion for another amount. A recipe or meal is picked as it is.
            Button { if let food = item.food { path.append(.portion(food)) } else { toggle() } } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).vpText(.body).multilineTextAlignment(.leading)
                    Text(item.detail).vpText(.small, color: VPColor.inkMuted).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.name), \(item.detail)")
            .accessibilityHint(item.food == nil ? "" : String(localized: "Choose another amount"))
            VPIconButton(
                systemImage: isPicked ? "checkmark" : "plus",
                label: isPicked
                    ? String(localized: "Remove \(item.name) from the selection")
                    : String(localized: "Add \(item.name)"),
                kind: isPicked ? .honey : .raised,
                action: toggle
            )
        }
        .padding(.horizontal, VPSpacing.m)
        .padding(.vertical, VPSpacing.s)
        .frame(minHeight: 64)
    }

    private func addPicked() {
        for item in picked {
            item.entries(day: day, meal: meal).forEach(context.insert)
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
