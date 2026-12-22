import SwiftData
import SwiftUI

/// Recipe: ingredients with amounts and a number of servings. Energy and macros per serving follow along.
/// Save it, or save it and log one serving right away.
struct RecipeScreen: View {
    let recipe: Recipe?
    let day: Date
    let meal: MealKind
    /// Called when done. `true` when a serving was logged too.
    let onDone: (Bool) -> Void

    @Environment(\.modelContext) private var context
    @State private var name: String
    @State private var servings: Double
    @State private var items: [Item]
    @State private var picksFood = false

    private struct Item: Identifiable {
        let id = UUID()
        let food: Food
        var amount: Double
    }

    init(recipe: Recipe? = nil, day: Date, meal: MealKind, onDone: @escaping (Bool) -> Void) {
        self.recipe = recipe
        self.day = day
        self.meal = meal
        self.onDone = onDone
        _name = State(initialValue: recipe?.name ?? "")
        _servings = State(initialValue: Double(recipe?.servings ?? 2))
        _items = State(initialValue: recipe?.sortedIngredients.compactMap { part in
            part.food.map { Item(food: $0, amount: part.amount) }
        } ?? [])
    }

    private var ingredients: [RecipeRule.Ingredient] {
        items.map { RecipeRule.Ingredient(per100: $0.food.per100, amount: $0.amount) }
    }

    private var canSave: Bool { RecipeRule.canSave(name: name, amounts: items.map(\.amount)) }

    var body: some View {
        VPDetailScreen(title: String(localized: "Recipe")) {
            VPCard {
                VStack(alignment: .leading, spacing: VPSpacing.s) {
                    Text(String(localized: "Name")).vpText(.label, color: VPColor.inkMuted).accessibilityHidden(true)
                    VPTextField(label: String(localized: "Name"), text: $name)
                }
            }
            VPCard(padding: 0) {
                VStack(spacing: 0) {
                    HStack {
                        Text(String(localized: "Ingredients")).vpText(.cardTitle)
                        Spacer()
                        Button { picksFood = true } label: {
                            Label(String(localized: "Add"), systemImage: "plus")
                        }
                        .buttonStyle(.vpSecondaryCompact)
                        .accessibilityLabel(String(localized: "Add ingredient"))
                    }
                    .padding(VPSpacing.m)
                    if items.isEmpty {
                        VPLine().padding(.horizontal, VPSpacing.m)
                        Text(String(localized: "Add the foods that go in, with the amount for the whole recipe."))
                            .vpText(.small, color: VPColor.inkMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(VPSpacing.m)
                    }
                    ForEach($items) { $item in
                        VPLine().padding(.horizontal, VPSpacing.m)
                        row($item)
                    }
                }
            }
            VPCard {
                VStack(alignment: .leading, spacing: VPSpacing.s) {
                    Text(String(localized: "Servings")).vpText(.cardTitle)
                    VPNumberInput(label: String(localized: "Servings"), value: $servings, range: 1...50, step: 1)
                }
            }
            VPCard {
                VStack(alignment: .leading, spacing: VPSpacing.m) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(String(localized: "Per serving")).vpText(.cardTitle)
                        Spacer()
                        if !items.isEmpty {
                            Text(String(localized: "about \(DisplayFormat.whole(RecipeRule.amountPerServing(ingredients, servings: Int(servings)))) g"))
                                .vpText(.small, color: VPColor.inkMuted)
                        }
                    }
                    VPNutrientsRow(nutrients: RecipeRule.perServing(ingredients, servings: Int(servings)))
                }
            }
        } bar: {
            Button(String(localized: "Save recipe")) { save(logs: false) }
                .buttonStyle(.vpPrimary)
                .disabled(!canSave)
            Button(String(localized: "Save and add 1 serving to \(meal.title.lowercased())")) { save(logs: true) }
                .buttonStyle(.vpQuiet)
                .disabled(!canSave)
        }
        .navigationDestination(isPresented: $picksFood) {
            PickFoodScreen(title: String(localized: "Add ingredient"), excluding: Set(items.map(\.food.id))) { food in
                items.append(Item(food: food, amount: food.usualPortion))
                picksFood = false
            }
        }
    }

    private func row(_ item: Binding<Item>) -> some View {
        let food = item.wrappedValue.food
        return HStack(spacing: VPSpacing.xs) {
            VStack(alignment: .leading, spacing: 2) {
                Text(food.name).vpText(.body).multilineTextAlignment(.leading)
                Text(vpKcal(food.nutrients(for: item.wrappedValue.amount).kcal)).vpText(.small, color: VPColor.inkMuted)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: VPSpacing.xxs)
            VPNumberInput(
                label: String(localized: "Amount of \(food.name)"), value: item.amount,
                range: 1...5000, step: 5, unit: food.unit.rawValue, size: .compact, showsSteppers: false, spreads: false
            )
            VPIconButton(systemImage: "trash", label: String(localized: "Remove \(food.name)")) {
                items.removeAll { $0.id == item.wrappedValue.id }
            }
        }
        .padding(.horizontal, VPSpacing.m)
        .padding(.vertical, VPSpacing.s)
        .frame(minHeight: 64)
    }

    private func save(logs: Bool) {
        guard canSave else { return }
        let saved = recipe ?? Recipe(name: name)
        if recipe == nil { context.insert(saved) }
        saved.apply(name: name, servings: Int(servings), ingredients: items.map { ($0.food, $0.amount) }, in: context)
        if logs { context.insert(LogEntry(recipe: saved, day: day, meal: meal)) }
        try? context.save()
        onDone(logs)
    }
}

/// One of your foods, picked from a list with search.
struct PickFoodScreen: View {
    let title: String
    var excluding: Set<UUID> = []
    let onPick: (Food) -> Void

    @Query(sort: \Food.name) private var foods: [Food]
    @State private var search = ""

    private var found: [Food] {
        foods.filter { !excluding.contains($0.id) && FoodSearch.matches(query: search, name: $0.name, brand: $0.brand) }
    }

    var body: some View {
        VPDetailScreen(title: title) {
            VPSearchField(prompt: String(localized: "Search your foods"), text: $search)
            if found.isEmpty {
                VPCard {
                    VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                        Text(foods.isEmpty ? String(localized: "No foods yet") : String(localized: "No food found"))
                            .vpText(.bodyStrong)
                        Text(String(localized: "Only foods you saved show up here. Log or create the product first, then add it."))
                            .vpText(.small, color: VPColor.inkMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VPCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(found.enumerated()), id: \.element.id) { index, food in
                            if index > 0 { VPLine().padding(.horizontal, VPSpacing.m) }
                            Button { onPick(food) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(food.name).vpText(.body).multilineTextAlignment(.leading)
                                    Text(String(localized: "\(DisplayFormat.whole(food.kcalPer100)) kcal per 100 \(food.unit.rawValue)"))
                                        .vpText(.small, color: VPColor.inkMuted)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, VPSpacing.m)
                                .padding(.vertical, VPSpacing.s)
                                .frame(minHeight: 64)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        } bar: {
            EmptyView()
        }
    }
}
