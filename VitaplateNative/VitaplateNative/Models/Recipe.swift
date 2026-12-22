import Foundation
import SwiftData

@Model
final class Recipe {
    @Attribute(.unique) var id: UUID
    var name: String
    var servings: Int
    var isFavourite: Bool
    var createdAt: Date
    @Relationship(deleteRule: .cascade, inverse: \RecipeIngredient.recipe)
    var ingredients: [RecipeIngredient]

    init(id: UUID = UUID(), name: String, servings: Int = 1, isFavourite: Bool = false, createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.servings = servings
        self.isFavourite = isFavourite
        self.createdAt = createdAt
        self.ingredients = []
    }

    var sortedIngredients: [RecipeIngredient] { ingredients.sorted { $0.position < $1.position } }

    private var ruleIngredients: [RecipeRule.Ingredient] {
        ingredients.compactMap { item in
            item.food.map { RecipeRule.Ingredient(per100: $0.per100, amount: item.amount) }
        }
    }

    var perServing: Nutrients { RecipeRule.perServing(ruleIngredients, servings: servings) }
    var amountPerServing: Double { RecipeRule.amountPerServing(ruleIngredients, servings: servings) }
}

@Model
final class RecipeIngredient {
    var recipe: Recipe?
    var food: Food?
    var amount: Double
    var position: Int

    init(food: Food, amount: Double, position: Int) {
        self.food = food
        self.amount = amount
        self.position = position
    }
}

/// A fixed set of foods with amounts, such as a weekday breakfast, logged in one tap.
@Model
final class SavedMeal {
    @Attribute(.unique) var id: UUID
    var name: String
    var isFavourite: Bool
    var createdAt: Date
    @Relationship(deleteRule: .cascade, inverse: \SavedMealItem.meal)
    var items: [SavedMealItem]

    init(id: UUID = UUID(), name: String, isFavourite: Bool = false, createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.isFavourite = isFavourite
        self.createdAt = createdAt
        self.items = []
    }

    var sortedItems: [SavedMealItem] { items.sorted { $0.position < $1.position } }

    var total: Nutrients {
        items.compactMap { item in item.food?.nutrients(for: item.amount) }.total()
    }
}

@Model
final class SavedMealItem {
    var meal: SavedMeal?
    var food: Food?
    var amount: Double
    var position: Int

    init(food: Food, amount: Double, position: Int) {
        self.food = food
        self.amount = amount
        self.position = position
    }
}
