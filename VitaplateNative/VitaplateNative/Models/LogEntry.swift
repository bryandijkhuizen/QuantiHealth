import Foundation
import SwiftData

/// One thing eaten. The nutrition values are a copy from the moment of logging:
/// changing a food or recipe later does not change history.
@Model
final class LogEntry {
    @Attribute(.unique) var id: UUID
    /// Start of the day the entry belongs to.
    var day: Date
    var mealRaw: String
    var name: String
    var amount: Double
    var unitRaw: String
    /// Household description of the amount, such as "4 slices". Empty when there is none.
    var portionName: String

    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var saturatedFat: Double?
    var fibre: Double?
    var salt: Double?

    /// Where the entry came from, to offer the same food again. Not used for the values.
    var foodID: UUID?
    var recipeID: UUID?
    var createdAt: Date

    init(
        id: UUID = UUID(), day: Date, meal: MealKind, name: String, amount: Double, unit: FoodUnit = .gram,
        portionName: String = "", nutrients: Nutrients, foodID: UUID? = nil, recipeID: UUID? = nil,
        createdAt: Date = .now, calendar: Calendar = .current
    ) {
        self.id = id
        self.day = calendar.startOfDay(for: day)
        self.mealRaw = meal.rawValue
        self.name = name
        self.amount = amount
        self.unitRaw = unit.rawValue
        self.portionName = portionName
        self.kcal = nutrients.kcal
        self.protein = nutrients.protein
        self.carbs = nutrients.carbs
        self.fat = nutrients.fat
        self.saturatedFat = nutrients.saturatedFat
        self.fibre = nutrients.fibre
        self.salt = nutrients.salt
        self.foodID = foodID
        self.recipeID = recipeID
        self.createdAt = createdAt
    }

    /// Logs an amount of a food, copying its values as they are now.
    convenience init(food: Food, amount: Double, day: Date, meal: MealKind, portionName: String = "", calendar: Calendar = .current) {
        self.init(
            day: day, meal: meal, name: food.name, amount: amount, unit: food.unit, portionName: portionName,
            nutrients: food.nutrients(for: amount), foodID: food.id, calendar: calendar
        )
    }

    var meal: MealKind {
        get { MealKind(rawValue: mealRaw) ?? .snacks }
        set { mealRaw = newValue.rawValue }
    }

    var unit: FoodUnit { FoodUnit(rawValue: unitRaw) ?? .gram }

    var nutrients: Nutrients {
        get {
            Nutrients(kcal: kcal, protein: protein, carbs: carbs, fat: fat, saturatedFat: saturatedFat, fibre: fibre, salt: salt)
        }
        set {
            kcal = newValue.kcal
            protein = newValue.protein
            carbs = newValue.carbs
            fat = newValue.fat
            saturatedFat = newValue.saturatedFat
            fibre = newValue.fibre
            salt = newValue.salt
        }
    }
}
