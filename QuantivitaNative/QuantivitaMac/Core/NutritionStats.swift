import Foundation

/// What was eaten on one day. A value that was not logged is nil.
struct FoodDay: Equatable, Identifiable {
    var day: Day
    var kcal: Double
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    /// From Apple Health; Vitaplate does not log water.
    var waterMl: Double?

    var id: Day { day }
}

/// The plan from Vitaplate: a maximum per day, higher on training days, and protein and fat in grams.
struct FoodPlan: Equatable {
    var restDayMaximum: Double
    var trainingExtra: Double
    /// 1 is Monday, 7 is Sunday.
    var trainingWeekdays: [Int]
    var proteinGrams: Double?
    var fatGrams: Double?

    func maximum(on day: Day) -> Double {
        restDayMaximum + (trainingWeekdays.contains(DayMath.weekdayIndex(day) + 1) ? trainingExtra : 0)
    }

    /// What is left of the maximum for carbohydrates, at 4 kcal a gram for protein and carbs and 9 for fat.
    func carbGrams(on day: Day) -> Double? {
        guard let proteinGrams, let fatGrams else { return nil }
        let left = maximum(on: day) - proteinGrams * 4 - fatGrams * 9
        return left > 0 ? (left / 4).rounded() : nil
    }
}

enum NutritionStats {
    /// How a day's energy compares with the plan's maximum.
    enum Status: String {
        case low = "Low", onTrack = "On track", over = "Over"
        /// Under this share of the maximum a day counts as low: likely not everything was logged.
        static let lowShare = 0.6, margin = 1.05

        static func of(kcal: Double, maximum: Double) -> Status {
            if kcal > maximum * margin { return .over }
            return kcal < maximum * lowShare ? .low : .onTrack
        }
    }

    struct Summary: Equatable {
        var days: [FoodDay]
        var daysInPeriod: Int
        var kcal: Double?
        var protein: Double?
        var carbs: Double?
        var fat: Double?
        var previousKcal: Double?
        /// Logged days at or under the maximum; nil without a plan.
        var onTrack: Int?
    }

    static func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }

    /// Averages over the days that have a log, never over the empty ones.
    static func summary(_ all: [FoodDay], period p: Period, plan: FoodPlan?) -> Summary {
        let days = all.filter { $0.day >= p.start && $0.day <= p.end }.sorted { $0.day < $1.day }
        var previous: [FoodDay] = []
        if let a = p.previousStart, let b = p.previousEnd { previous = all.filter { $0.day >= a && $0.day <= b } }
        return Summary(
            days: days, daysInPeriod: p.end - max(p.start, all.map(\.day).min() ?? p.start) + 1,
            kcal: mean(days.map(\.kcal)), protein: mean(days.compactMap(\.protein)), carbs: mean(days.compactMap(\.carbs)), fat: mean(days.compactMap(\.fat)),
            previousKcal: mean(previous.map(\.kcal)),
            onTrack: plan.map { plan in days.filter { Status.of(kcal: $0.kcal, maximum: plan.maximum(on: $0.day)) == .onTrack }.count })
    }

    static func change(_ s: Summary, previousLabel: String?) -> Delta {
        guard let now = s.kcal, let before = s.previousKcal, let previousLabel else { return .notEnough }
        let diff = (now - before).rounded()
        if diff == 0 { return Delta(direction: .same, text: "Same as \(previousLabel)") }
        return Delta(direction: diff > 0 ? .up : .down, text: "\(Fmt.num(abs(diff))) kcal \(diff > 0 ? "more" : "less")")
    }

    /// Made-up days for the sample data: the same every time, with a day missing now and then.
    static func sample(today: Day) -> (plan: FoodPlan, days: [FoodDay]) {
        let plan = FoodPlan(restDayMaximum: 2300, trainingExtra: 350, trainingWeekdays: [1, 3, 5, 6], proteinGrams: 150, fatGrams: 75)
        let days: [FoodDay] = (0..<365).compactMap { back in
            let day = today - back, x = Double(day)
            if day % 17 == 0 || (60...63).contains(back) { return nil }
            let part = back == 0 ? 0.55 : 1.0
            let kcal = (plan.maximum(on: day) * (0.93 + sin(x * 1.3) * 0.09 + (day % 11 == 0 ? 0.14 : 0)) * part).rounded()
            let protein = ((138 + sin(x / 2) * 18) * part).rounded(), fat = ((72 + cos(x) * 10) * part).rounded()
            return FoodDay(day: day, kcal: kcal, protein: protein, carbs: ((kcal - protein * 4 - fat * 9) / 4).rounded(), fat: fat)
        }
        return (plan, days.reversed())
    }
}
