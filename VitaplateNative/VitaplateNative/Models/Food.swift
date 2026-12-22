import Foundation
import SwiftData

enum FoodUnit: String, Codable, CaseIterable, Sendable {
    case gram = "g"
    case millilitre = "ml"
}

enum FoodSource: String, Codable, Sendable {
    case own
    case openFoodFacts
}

@Model
final class Food {
    @Attribute(.unique) var id: UUID
    var name: String
    var brand: String
    var unitRaw: String

    // Values per 100 g or ml.
    var kcalPer100: Double
    var proteinPer100: Double
    var carbsPer100: Double
    var fatPer100: Double
    var saturatedFatPer100: Double?
    var fibrePer100: Double?
    var saltPer100: Double?

    /// Usual portion in the food's unit, filled in when the food is picked.
    var usualPortion: Double
    /// Household name of that portion, such as "1 fillet". Empty when there is none.
    var usualPortionName: String
    /// One food can have several barcodes, for example the same skyr in a bigger tub.
    var barcodes: [String]
    var isFavourite: Bool
    var sourceRaw: String
    var createdAt: Date

    init(
        id: UUID = UUID(), name: String, brand: String = "", unit: FoodUnit = .gram,
        per100: Nutrients, usualPortion: Double = 100, usualPortionName: String = "",
        barcodes: [String] = [], isFavourite: Bool = false, source: FoodSource = .own, createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.brand = brand
        self.unitRaw = unit.rawValue
        self.kcalPer100 = per100.kcal
        self.proteinPer100 = per100.protein
        self.carbsPer100 = per100.carbs
        self.fatPer100 = per100.fat
        self.saturatedFatPer100 = per100.saturatedFat
        self.fibrePer100 = per100.fibre
        self.saltPer100 = per100.salt
        self.usualPortion = usualPortion
        self.usualPortionName = usualPortionName
        self.barcodes = barcodes
        self.isFavourite = isFavourite
        self.sourceRaw = source.rawValue
        self.createdAt = createdAt
    }

    var unit: FoodUnit {
        get { FoodUnit(rawValue: unitRaw) ?? .gram }
        set { unitRaw = newValue.rawValue }
    }

    var source: FoodSource {
        get { FoodSource(rawValue: sourceRaw) ?? .own }
        set { sourceRaw = newValue.rawValue }
    }

    var per100: Nutrients {
        get {
            Nutrients(
                kcal: kcalPer100, protein: proteinPer100, carbs: carbsPer100, fat: fatPer100,
                saturatedFat: saturatedFatPer100, fibre: fibrePer100, salt: saltPer100
            )
        }
        set {
            kcalPer100 = newValue.kcal
            proteinPer100 = newValue.protein
            carbsPer100 = newValue.carbs
            fatPer100 = newValue.fat
            saturatedFatPer100 = newValue.saturatedFat
            fibrePer100 = newValue.fibre
            saltPer100 = newValue.salt
        }
    }

    func nutrients(for amount: Double) -> Nutrients {
        PortionRule.nutrients(per100: per100, amount: amount)
    }
}
