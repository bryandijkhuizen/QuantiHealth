import Foundation

/// Energy and macros for some amount of food. Always unrounded: round only when showing.
struct Nutrients: Equatable, Codable, Sendable {
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    /// Optional extras. `nil` means unknown, which is different from zero.
    var saturatedFat: Double?
    var fibre: Double?
    var salt: Double?

    init(
        kcal: Double, protein: Double, carbs: Double, fat: Double,
        saturatedFat: Double? = nil, fibre: Double? = nil, salt: Double? = nil
    ) {
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.saturatedFat = saturatedFat
        self.fibre = fibre
        self.salt = salt
    }

    static let zero = Nutrients(kcal: 0, protein: 0, carbs: 0, fat: 0)

    func scaled(by factor: Double) -> Nutrients {
        Nutrients(
            kcal: kcal * factor, protein: protein * factor, carbs: carbs * factor, fat: fat * factor,
            saturatedFat: saturatedFat.map { $0 * factor },
            fibre: fibre.map { $0 * factor },
            salt: salt.map { $0 * factor }
        )
    }

    /// An extra stays unknown only when both sides are unknown; otherwise the known part counts.
    static func + (lhs: Nutrients, rhs: Nutrients) -> Nutrients {
        func add(_ a: Double?, _ b: Double?) -> Double? {
            a == nil && b == nil ? nil : (a ?? 0) + (b ?? 0)
        }
        return Nutrients(
            kcal: lhs.kcal + rhs.kcal, protein: lhs.protein + rhs.protein,
            carbs: lhs.carbs + rhs.carbs, fat: lhs.fat + rhs.fat,
            saturatedFat: add(lhs.saturatedFat, rhs.saturatedFat),
            fibre: add(lhs.fibre, rhs.fibre),
            salt: add(lhs.salt, rhs.salt)
        )
    }
}

extension Sequence where Element == Nutrients {
    func total() -> Nutrients { reduce(.zero, +) }
}
