import Foundation

/// ISO weekday: Monday is 1, Sunday is 7.
enum Weekday: Int, CaseIterable, Codable, Sendable {
    case monday = 1, tuesday, wednesday, thursday, friday, saturday, sunday

    init(date: Date, calendar: Calendar = .current) {
        // Calendar counts Sunday as 1.
        let value = calendar.component(.weekday, from: date)
        self = Weekday(rawValue: value == 1 ? 7 : value - 1) ?? .monday
    }
}

/// The numbers of a plan, without storage. `Plan` (SwiftData) converts to this.
struct PlanSettings: Equatable, Sendable {
    var restDayMaximum: Double
    var trainingExtra: Double
    var trainingDays: Set<Weekday>
    var proteinGrams: Double
    var fatGrams: Double
}

struct MacroTargets: Equatable, Sendable {
    var protein: Double
    var carbs: Double
    var fat: Double
}

enum PlanRule {
    static let kcalPerKg: Double = 7700
    static let kcalPerGramProtein: Double = 4
    static let kcalPerGramCarbs: Double = 4
    static let kcalPerGramFat: Double = 9

    static func isTrainingDay(_ weekday: Weekday, in plan: PlanSettings) -> Bool {
        plan.trainingDays.contains(weekday)
    }

    /// Rest-day maximum, plus the extra when that weekday is a chosen training day.
    /// The chosen days count, not whether a workout really happened.
    static func dayMaximum(_ plan: PlanSettings, on weekday: Weekday) -> Double {
        plan.restDayMaximum + (isTrainingDay(weekday, in: plan) ? plan.trainingExtra : 0)
    }

    static func trainingDayMaximum(_ plan: PlanSettings) -> Double {
        plan.restDayMaximum + plan.trainingExtra
    }

    /// Protein and fat are fixed grams; carbs fill what is left, never below zero.
    static func carbs(dayMaximum: Double, proteinGrams: Double, fatGrams: Double) -> Double {
        max(0, (dayMaximum - proteinGrams * kcalPerGramProtein - fatGrams * kcalPerGramFat) / kcalPerGramCarbs)
    }

    static func macros(_ plan: PlanSettings, on weekday: Weekday) -> MacroTargets {
        macros(plan, dayMaximum: dayMaximum(plan, on: weekday))
    }

    static func macros(_ plan: PlanSettings, dayMaximum: Double) -> MacroTargets {
        MacroTargets(
            protein: plan.proteinGrams,
            carbs: carbs(dayMaximum: dayMaximum, proteinGrams: plan.proteinGrams, fatGrams: plan.fatGrams),
            fat: plan.fatGrams
        )
    }

    /// What the plan really comes to per day over a whole week.
    static func weeklyAverage(_ plan: PlanSettings) -> Double {
        plan.restDayMaximum + plan.trainingExtra * Double(plan.trainingDays.count) / 7
    }

    /// Effect of the plan in kg per week. Positive is gaining.
    static func weeklyWeightChange(_ plan: PlanSettings, expenditure: Double) -> Double {
        (weeklyAverage(plan) - expenditure) * 7 / kcalPerKg
    }
}

/// Picks the plan that applies on a day: the newest one that started on or before it.
/// A change makes a new plan from today, so older days keep their own maximum.
enum PlanHistory {
    static func plan<P>(for day: Date, in plans: [P], effectiveFrom: (P) -> Date) -> P? {
        plans
            .filter { effectiveFrom($0) <= day }
            .max { effectiveFrom($0) < effectiveFrom($1) }
    }
}
