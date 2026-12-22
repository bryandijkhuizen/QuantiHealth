import Foundation

/// One day in the week overview.
struct WeekDay: Equatable, Sendable {
    var date: Date
    /// `nil` when nothing was logged that day.
    var eaten: Nutrients?
    /// `nil` when there was no plan that day.
    var maximum: Double?
    var targets: MacroTargets?
    var isTrainingDay: Bool
    var isToday: Bool

    /// kcal above the maximum. `nil` when at or below it, or without a plan.
    var over: Double? {
        guard let eaten, let maximum, eaten.kcal > maximum else { return nil }
        return eaten.kcal - maximum
    }

    /// Counts for the averages: a finished day with food logged.
    var isFull: Bool { !isToday && eaten != nil }
}

struct WeekSummary: Equatable, Sendable {
    /// How many days the averages are made of.
    var fullDays: Int
    var averageEaten: Nutrients?
    /// Average of the maxima of the same days.
    var averageMaximum: Double?
    var averageTargets: MacroTargets?

    /// Positive when the average is below the maximum.
    var belowMaximum: Double? {
        guard let averageEaten, let averageMaximum else { return nil }
        return averageMaximum - averageEaten.kcal
    }
}

enum WeekRule {
    /// Averages over full days only: today is not finished, and a day without food was not logged.
    static func summary(_ days: [WeekDay]) -> WeekSummary {
        let full = days.filter(\.isFull)
        guard !full.isEmpty else { return WeekSummary(fullDays: 0) }
        let count = Double(full.count)
        let maxima = full.compactMap(\.maximum)
        let targets = full.compactMap(\.targets)
        return WeekSummary(
            fullDays: full.count,
            averageEaten: full.compactMap(\.eaten).total().scaled(by: 1 / count),
            averageMaximum: maxima.isEmpty ? nil : maxima.reduce(0, +) / Double(maxima.count),
            averageTargets: targets.isEmpty ? nil : MacroTargets(
                protein: targets.map(\.protein).reduce(0, +) / Double(targets.count),
                carbs: targets.map(\.carbs).reduce(0, +) / Double(targets.count),
                fat: targets.map(\.fat).reduce(0, +) / Double(targets.count)
            )
        )
    }

    /// The value at the top of the chart: the highest bar or maximum of the week.
    static func chartTop(_ days: [WeekDay]) -> Double {
        days.flatMap { [$0.eaten?.kcal, $0.maximum].compactMap { $0 } }.max() ?? 0
    }

    /// Whether eating this much more (or less) than burned goes the way of the goal.
    static func fitsGoal(_ kind: GoalKind, eatenMinusBurned: Double) -> Bool {
        switch kind {
        case .loseWeight: eatenMinusBurned < 0
        case .buildMuscle: eatenMinusBurned > 0
        case .maintain: abs(eatenMinusBurned) <= 100
        }
    }
}
