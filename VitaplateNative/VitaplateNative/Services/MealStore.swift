import Foundation
import SwiftData

extension LogEntry {
    /// The same entry on another day or meal, with the values as they were logged then.
    func copy(to day: Date, meal: MealKind, calendar: Calendar = .current) -> LogEntry {
        LogEntry(
            day: day, meal: meal, name: name, amount: amount, unit: unit, portionName: portionName,
            nutrients: nutrients, foodID: foodID, recipeID: recipeID, calendar: calendar
        )
    }

    /// Logs servings of a recipe, copying its values as they are now.
    convenience init(recipe: Recipe, servings: Double = 1, day: Date, meal: MealKind, calendar: Calendar = .current) {
        self.init(
            day: day, meal: meal, name: recipe.name, amount: recipe.amountPerServing * servings,
            portionName: RecipeRule.servingsText(servings), nutrients: recipe.perServing.scaled(by: servings),
            recipeID: recipe.id, calendar: calendar
        )
    }
}

extension Recipe {
    /// Replaces name, servings and ingredients in one go.
    func apply(name: String, servings: Int, ingredients: [(food: Food, amount: Double)], in context: ModelContext) {
        self.name = name.trimmingCharacters(in: .whitespaces)
        self.servings = max(1, servings)
        for old in self.ingredients { context.delete(old) }
        self.ingredients = ingredients.enumerated().map { index, item in
            RecipeIngredient(food: item.food, amount: item.amount, position: index)
        }
    }
}

extension SavedMeal {
    /// A meal made from what was logged. Entries without a food of your own, such as an estimate, cannot come along.
    convenience init?(name: String, from entries: [LogEntry], foods: [Food]) {
        let byID = Dictionary(foods.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let parts = entries.compactMap { entry in
            entry.foodID.flatMap { byID[$0] }.map { (food: $0, amount: entry.amount) }
        }
        guard !parts.isEmpty else { return nil }
        self.init(name: name.trimmingCharacters(in: .whitespaces))
        self.items = parts.enumerated().map { index, part in
            SavedMealItem(food: part.food, amount: part.amount, position: index)
        }
    }

    /// One entry per food, with the values as they are now.
    func entries(day: Date, meal: MealKind, calendar: Calendar = .current) -> [LogEntry] {
        sortedItems.compactMap { item in
            item.food.map { LogEntry(food: $0, amount: item.amount, day: day, meal: meal, portionName: "", calendar: calendar) }
        }
    }

    /// "Skyr, oats, blueberries".
    var summary: String {
        let names = sortedItems.compactMap { $0.food?.name.components(separatedBy: ",").first }
        guard let first = names.first else { return "" }
        return ([first] + names.dropFirst().map { $0.lowercased() }).joined(separator: ", ")
    }
}
