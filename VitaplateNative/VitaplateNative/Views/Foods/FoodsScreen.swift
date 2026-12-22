import SwiftData
import SwiftUI

/// Foods: saved meals and recipes, your own foods and your favourites. Tap one to log it.
struct FoodsScreen: View {
    @Query(sort: \Food.name) private var foods: [Food]
    @Query(sort: \Recipe.name) private var recipes: [Recipe]
    @Query(sort: \SavedMeal.name) private var savedMeals: [SavedMeal]
    @Query private var slots: [MealSlot]
    @Environment(\.modelContext) private var context

    @State private var search = ""
    @State private var logging: Food?
    @State private var addsFood = false
    @State private var removing: Food?
    @State private var recipeRoute: RecipeRoute?
    @State private var removingSet: FoodSet?
    @State private var lastLogged: Logged?

    private enum RecipeRoute: Hashable {
        case new
        case edit(Recipe)
    }

    /// A saved meal or a recipe: both are logged whole with one tap.
    private enum FoodSet: Identifiable {
        case meal(SavedMeal)
        case recipe(Recipe)

        var id: UUID {
            switch self {
            case let .meal(meal): meal.id
            case let .recipe(recipe): recipe.id
            }
        }

        var name: String {
            switch self {
            case let .meal(meal): meal.name
            case let .recipe(recipe): recipe.name
            }
        }

        var isFavourite: Bool {
            switch self {
            case let .meal(meal): meal.isFavourite
            case let .recipe(recipe): recipe.isFavourite
            }
        }

        var detail: String {
            switch self {
            case let .meal(meal): meal.summary
            case let .recipe(recipe): String(localized: "Recipe, \(RecipeRule.servingsText(Double(recipe.servings)))")
            }
        }

        var kcal: Double {
            switch self {
            case let .meal(meal): meal.total.kcal
            case let .recipe(recipe): recipe.perServing.kcal
            }
        }
    }

    /// What the last tap logged, so it can be undone.
    private struct Logged {
        let name: String
        let meal: MealKind
        let entries: [LogEntry]
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }
    private var suggestedMeal: MealKind {
        MealRule.suggested(at: .now, among: slots.filter(\.isEnabled).map(\.kind))
    }

    private var sets: [FoodSet] {
        (savedMeals.map(FoodSet.meal) + recipes.map(FoodSet.recipe))
            .filter { FoodSearch.matches(query: search, name: $0.name, brand: "") }
            .sorted { ($0.isFavourite ? 0 : 1, $0.name) < ($1.isFavourite ? 0 : 1, $1.name) }
    }

    private var found: [Food] {
        foods.filter { FoodSearch.matches(query: search, name: $0.name, brand: $0.brand) }
    }

    var body: some View {
        NavigationStack {
            VPScreen(title: String(localized: "Foods")) {
                Button { addsFood = true } label: {
                    Label(String(localized: "New food"), systemImage: "plus")
                }
                .buttonStyle(.vpSecondaryCompact)
            } content: {
                VPSearchField(prompt: String(localized: "Search your foods and meals"), text: $search)
                if let lastLogged {
                    VPCard {
                        HStack(spacing: VPSpacing.s) {
                            Text(String(localized: "\(lastLogged.name) added to \(lastLogged.meal.title.lowercased())"))
                                .vpText(.bodyStrong)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button(String(localized: "Undo")) { undo() }.buttonStyle(.vpSecondaryCompact)
                        }
                    }
                }
                setsSection
                if foods.isEmpty {
                    note(String(localized: "No foods yet"), String(localized: "Make a food once and log it in a few taps from then on."))
                } else if found.isEmpty {
                    if sets.isEmpty {
                        note(String(localized: "No food found"), String(localized: "Check the spelling, or add it as a new food."))
                    }
                } else {
                    section(String(localized: "Your own foods"), found.filter { $0.source == .own })
                    section(String(localized: "Favourites"), found.filter { $0.source != .own && $0.isFavourite })
                }
            }
            .navigationDestination(isPresented: $addsFood) {
                AddYourOwnScreen { addsFood = false }
            }
            .navigationDestination(item: $recipeRoute) { route in
                let recipe: Recipe? = if case let .edit(recipe) = route { recipe } else { nil }
                RecipeScreen(recipe: recipe, day: today, meal: suggestedMeal) { _ in recipeRoute = nil }
            }
        }
        .sheet(item: $logging) { food in
            LogOneFoodSheet(food: food)
        }
        .confirmationDialog(
            String(localized: "Delete \(removing?.name ?? "")?"),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Delete food"), role: .destructive) {
                if let removing { context.delete(removing) }
                try? context.save()
                removing = nil
            }
        } message: {
            Text(String(localized: "What you already logged stays as it is."))
        }
        .confirmationDialog(
            String(localized: "Delete \(removingSet?.name ?? "")?"),
            isPresented: Binding(get: { removingSet != nil }, set: { if !$0 { removingSet = nil } }),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Delete"), role: .destructive) {
                switch removingSet {
                case let .meal(meal): context.delete(meal)
                case let .recipe(recipe): context.delete(recipe)
                case nil: break
                }
                try? context.save()
                removingSet = nil
            }
        } message: {
            Text(String(localized: "What you already logged stays as it is."))
        }
    }

    @ViewBuilder
    private var setsSection: some View {
        let sets = sets
        HStack {
            VPSectionLabel(text: String(localized: "Meals and recipes"))
            Spacer()
            Button { recipeRoute = .new } label: {
                Label(String(localized: "New recipe"), systemImage: "plus")
            }
            .buttonStyle(.vpSecondaryCompact)
        }
        if !sets.isEmpty {
            VPCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(sets.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { VPLine().padding(.horizontal, VPSpacing.m) }
                        setRow(item)
                    }
                }
            }
        }
        if savedMeals.isEmpty, search.isEmpty {
            Text(String(localized: "To save a meal, touch and hold its name on Today."))
                .vpText(.small, color: VPColor.inkMuted)
                .padding(.horizontal, VPSpacing.xxs)
        }
    }

    private func setRow(_ item: FoodSet) -> some View {
        Button { log(item) } label: {
            HStack(spacing: VPSpacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).vpText(.body).multilineTextAlignment(.leading)
                    Text(item.detail).vpText(.small, color: VPColor.inkMuted).multilineTextAlignment(.leading)
                }
                Spacer(minLength: VPSpacing.xs)
                if item.isFavourite {
                    Image(systemName: "star.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(VPColor.honeyText)
                        .accessibilityLabel(String(localized: "Favourite"))
                }
                Text(DisplayFormat.whole(item.kcal)).vpText(.bodyStrong)
            }
            .padding(.horizontal, VPSpacing.m)
            .padding(.vertical, VPSpacing.s)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.name), \(item.detail), \(vpKcal(item.kcal))")
        .accessibilityHint(String(localized: "Log to \(suggestedMeal.title.lowercased())"))
        .contextMenu {
            Button(item.isFavourite ? String(localized: "Remove from favourites") : String(localized: "Save as favourite"), systemImage: "star") {
                switch item {
                case let .meal(meal): meal.isFavourite.toggle()
                case let .recipe(recipe): recipe.isFavourite.toggle()
                }
            }
            if case let .recipe(recipe) = item {
                Button(String(localized: "Change recipe"), systemImage: "pencil") { recipeRoute = .edit(recipe) }
            }
            Button(String(localized: "Delete"), systemImage: "trash", role: .destructive) { removingSet = item }
        }
    }

    /// Logs the whole meal, or one serving of the recipe, to the meal that fits the time of day.
    private func log(_ item: FoodSet) {
        let meal = suggestedMeal
        let entries: [LogEntry]
        switch item {
        case let .meal(saved): entries = saved.entries(day: today, meal: meal)
        case let .recipe(recipe): entries = [LogEntry(recipe: recipe, day: today, meal: meal)]
        }
        guard !entries.isEmpty else { return }
        entries.forEach(context.insert)
        try? context.save()
        lastLogged = Logged(name: item.name, meal: meal, entries: entries)
    }

    private func undo() {
        lastLogged?.entries.forEach(context.delete)
        try? context.save()
        lastLogged = nil
    }

    private func note(_ title: String, _ message: String) -> some View {
        VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                Text(title).vpText(.bodyStrong)
                Text(message).vpText(.small, color: VPColor.inkMuted)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [Food]) -> some View {
        if !items.isEmpty {
            VPSectionLabel(text: title)
            VPCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, food in
                        if index > 0 { VPLine().padding(.horizontal, VPSpacing.m) }
                        row(food)
                    }
                }
            }
        }
    }

    private func row(_ food: Food) -> some View {
        let portion = food.usualPortionName.isEmpty
            ? food.unit.text(food.usualPortion)
            : "\(food.usualPortionName) · \(food.unit.text(food.usualPortion))"
        let kcal = food.nutrients(for: food.usualPortion).kcal
        return Button { logging = food } label: {
            HStack(spacing: VPSpacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(food.name).vpText(.body).multilineTextAlignment(.leading)
                    Text(portion).vpText(.small, color: VPColor.inkMuted)
                }
                Spacer(minLength: VPSpacing.xs)
                if food.isFavourite {
                    Image(systemName: "star.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(VPColor.honeyText)
                        .accessibilityLabel(String(localized: "Favourite"))
                }
                Text(DisplayFormat.whole(kcal)).vpText(.bodyStrong)
            }
            .padding(.horizontal, VPSpacing.m)
            .padding(.vertical, VPSpacing.s)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(food.name), \(portion), \(vpKcal(kcal))")
        .accessibilityHint(String(localized: "Log this food"))
        .contextMenu {
            Button(food.isFavourite ? String(localized: "Remove from favourites") : String(localized: "Save as favourite"), systemImage: "star") {
                food.isFavourite.toggle()
            }
            Button(String(localized: "Delete food"), systemImage: "trash", role: .destructive) { removing = food }
        }
    }
}

/// Portion as a sheet, to log one food from Foods to today.
private struct LogOneFoodSheet: View {
    let food: Food
    @Query private var slots: [MealSlot]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PortionScreen(
                food: food, day: Calendar.current.startOfDay(for: .now),
                meal: MealRule.suggested(at: .now, among: slots.filter(\.isEnabled).map(\.kind)),
                lastAmount: nil
            ) { dismiss() }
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
