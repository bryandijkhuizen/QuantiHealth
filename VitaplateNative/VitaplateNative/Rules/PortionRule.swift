import Foundation

enum PortionRule {
    /// Value per 100 (g or ml) × amount ÷ 100.
    static func nutrients(per100: Nutrients, amount: Double) -> Nutrients {
        per100.scaled(by: max(0, amount) / 100)
    }
}

enum RecipeRule {
    struct Ingredient: Equatable, Sendable {
        var per100: Nutrients
        var amount: Double
    }

    static func total(_ ingredients: [Ingredient]) -> Nutrients {
        ingredients.map { PortionRule.nutrients(per100: $0.per100, amount: $0.amount) }.total()
    }

    /// Sum of all ingredients ÷ number of servings.
    static func perServing(_ ingredients: [Ingredient], servings: Int) -> Nutrients {
        total(ingredients).scaled(by: 1 / Double(max(1, servings)))
    }

    /// A recipe needs a name and at least one ingredient with an amount.
    static func canSave(name: String, amounts: [Double]) -> Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !amounts.isEmpty && amounts.allSatisfy { $0 > 0 }
    }

    /// "1 serving", "2 servings", "0.5 servings".
    static func servingsText(_ servings: Double) -> String {
        servings == 1 ? String(localized: "1 serving") : String(localized: "\(DisplayFormat.amount(servings)) servings")
    }

    /// Weight of one serving, counting ml as g. Shown as "about 425 g".
    static func amountPerServing(_ ingredients: [Ingredient], servings: Int) -> Double {
        ingredients.reduce(0) { $0 + max(0, $1.amount) } / Double(max(1, servings))
    }
}

/// Checks whether typed macros and energy belong together (Add your own).
enum MacroEnergyCheck {
    static func energy(protein: Double, carbs: Double, fat: Double) -> Double {
        protein * 4 + carbs * 4 + fat * 9
    }

    /// Labels round, and fibre and polyols count for less than 4 kcal per gram, so a small gap is normal:
    /// up to 10% of the stated energy, or 25 kcal when that is more.
    static func matches(kcal: Double, protein: Double, carbs: Double, fat: Double) -> Bool {
        abs(kcal - energy(protein: protein, carbs: carbs, fat: fat)) <= max(25, kcal * 0.10)
    }
}
