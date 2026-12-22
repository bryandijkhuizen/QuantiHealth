import Foundation
import SwiftData

enum VitaplateStore {
    static let models: [any PersistentModel.Type] = [
        Food.self, Recipe.self, RecipeIngredient.self, SavedMeal.self, SavedMealItem.self,
        LogEntry.self, Plan.self, MealSlot.self, Profile.self,
    ]

    /// On-device storage. Version 1 has no account and no server.
    static func container(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(models)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
