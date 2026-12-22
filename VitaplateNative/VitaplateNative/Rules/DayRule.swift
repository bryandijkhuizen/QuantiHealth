import Foundation

/// What a day comes to: eaten against the maximum and macro targets of that day.
struct DaySummary: Equatable, Sendable {
    var eaten: Nutrients
    /// `nil` when there is no plan for the day. Logging works without one.
    var maximum: Double?
    var targets: MacroTargets?
    var isTrainingDay: Bool

    /// Negative when above the maximum. That is not an error, only a number.
    var left: Double? { maximum.map { $0 - eaten.kcal } }

    var progress: Double? {
        guard let maximum, maximum > 0 else { return nil }
        return eaten.kcal / maximum
    }

    func adding(_ portion: Nutrients) -> DaySummary {
        var copy = self
        copy.eaten = eaten + portion
        return copy
    }
}

enum DayRule {
    static func summary(eaten: [Nutrients], plan: PlanSettings?, weekday: Weekday) -> DaySummary {
        guard let plan else {
            return DaySummary(eaten: eaten.total(), maximum: nil, targets: nil, isTrainingDay: false)
        }
        let maximum = PlanRule.dayMaximum(plan, on: weekday)
        return DaySummary(
            eaten: eaten.total(), maximum: maximum,
            targets: PlanRule.macros(plan, dayMaximum: maximum),
            isTrainingDay: PlanRule.isTrainingDay(weekday, in: plan)
        )
    }
}

enum MealRule {
    /// The meals shown on a day: the ones switched on, plus any that already have food that day.
    /// A meal that is switched off while it has food stays visible until the next day.
    static func visible(enabled: Set<MealKind>, withFood: Set<MealKind>) -> [MealKind] {
        MealKind.allCases.filter { enabled.contains($0) || withFood.contains($0) }
    }

    /// The meal that fits the time of day, to preselect in Log food.
    static func suggested(at date: Date, among meals: [MealKind], calendar: Calendar = .current) -> MealKind {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (parts.hour ?? 12) * 60 + (parts.minute ?? 0)
        let byClock: MealKind
        switch minutes {
        case ..<(10 * 60): byClock = .breakfast
        case ..<(11 * 60 + 30): byClock = .afterBreakfast
        case ..<(14 * 60): byClock = .lunch
        case ..<(17 * 60): byClock = .afterLunch
        case ..<(20 * 60 + 30): byClock = .dinner
        default: byClock = .afterDinner
        }
        let ordered = meals.sorted { $0.position < $1.position }
        // Snacks has no time of its own, so it is only picked when nothing else is on.
        let timed = ordered.filter { $0 != .snacks }
        guard !timed.isEmpty else { return ordered.first ?? .snacks }
        if timed.contains(byClock) { return byClock }
        // Otherwise the last meal that has already started, or the first of the day.
        return timed.last { $0.position <= byClock.position } ?? timed[0]
    }
}

/// 'Often at dinner': what someone usually eats at a meal, with the portion of last time.
enum FrequentFoods {
    struct Logged: Equatable, Sendable {
        var foodID: UUID
        var meal: MealKind
        var amount: Double
        var loggedAt: Date
    }

    struct Suggestion: Equatable, Sendable {
        var foodID: UUID
        /// The amount logged at this meal last time.
        var amount: Double
        var count: Int
    }

    static func suggestions(from history: [Logged], meal: MealKind, limit: Int = 6) -> [Suggestion] {
        var newest: [UUID: Logged] = [:]
        var counts: [UUID: Int] = [:]
        for item in history where item.meal == meal {
            counts[item.foodID, default: 0] += 1
            if let current = newest[item.foodID], current.loggedAt >= item.loggedAt { continue }
            newest[item.foodID] = item
        }
        return newest.values
            .sorted { a, b in
                let countA = counts[a.foodID] ?? 0, countB = counts[b.foodID] ?? 0
                if countA != countB { return countA > countB }
                if a.loggedAt != b.loggedAt { return a.loggedAt > b.loggedAt }
                return a.foodID.uuidString < b.foodID.uuidString
            }
            .prefix(limit)
            .map { Suggestion(foodID: $0.foodID, amount: $0.amount, count: counts[$0.foodID] ?? 0) }
    }
}

/// The fixed amounts under the number on Portion.
enum PortionPresets {
    struct Preset: Equatable, Sendable {
        var amount: Double
        /// Household name such as "1 fillet". Empty for a plain amount.
        var name: String
    }

    /// 100, the usual portion and the amount of last time, without doubles, smallest first.
    static func presets(usualPortion: Double, usualPortionName: String, lastAmount: Double?) -> [Preset] {
        var result = [Preset(amount: 100, name: "")]
        if usualPortion > 0 {
            if let index = result.firstIndex(where: { $0.amount == usualPortion }) {
                result[index].name = usualPortionName
            } else {
                result.append(Preset(amount: usualPortion, name: usualPortionName))
            }
        }
        if let lastAmount, lastAmount > 0, !result.contains(where: { $0.amount == lastAmount }) {
            result.append(Preset(amount: lastAmount, name: ""))
        }
        return result.sorted { $0.amount < $1.amount }
    }
}

enum FoodSearch {
    /// Matches every typed word somewhere in the name or brand, ignoring case and accents.
    static func matches(query: String, name: String, brand: String) -> Bool {
        let words = normalised(query).split(separator: " ")
        guard !words.isEmpty else { return true }
        let haystack = normalised(name + " " + brand)
        return words.allSatisfy { haystack.contains($0) }
    }

    private static func normalised(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
