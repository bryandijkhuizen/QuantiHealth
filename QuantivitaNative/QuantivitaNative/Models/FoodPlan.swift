import Foundation

/// The plan from Vitaplate: a maximum per day, higher on training days, and protein and fat in grams.
/// Shared by the iPhone and the Mac, so both hold a day against the same numbers.
struct FoodPlan: Equatable {
    var restDayMaximum: Double
    var trainingExtra: Double
    /// 1 is Monday, 7 is Sunday.
    var trainingWeekdays: [Int]
    var proteinGrams: Double?
    var fatGrams: Double?

    /// `weekday` is 1 for Monday up to 7 for Sunday.
    func maximum(weekday: Int) -> Double {
        restDayMaximum + (trainingWeekdays.contains(weekday) ? trainingExtra : 0)
    }

    /// Whether this day has a higher maximum than a rest day.
    func isTrainingDay(weekday: Int) -> Bool { maximum(weekday: weekday) > restDayMaximum }

    /// What is left of the maximum for carbohydrates, at 4 kcal a gram for protein and carbs and 9 for fat.
    func carbGrams(weekday: Int) -> Double? {
        guard let proteinGrams, let fatGrams else { return nil }
        let left = maximum(weekday: weekday) - proteinGrams * 4 - fatGrams * 9
        return left > 0 ? (left / 4).rounded() : nil
    }
}

/// How a day's energy compares with the plan's maximum.
enum FoodStatus: String {
    case low = "Low", onTrack = "On track", over = "Over"
    /// Under this share of the maximum a day counts as low: likely not everything was logged.
    static let lowShare = 0.6, margin = 1.05

    static func of(kcal: Double, maximum: Double) -> FoodStatus {
        if kcal > maximum * margin { return .over }
        return kcal < maximum * lowShare ? .low : .onTrack
    }
}
