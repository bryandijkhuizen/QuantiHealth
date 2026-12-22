import Foundation

enum GoalKind: String, CaseIterable, Codable, Sendable {
    case loseWeight, maintain, buildMuscle
}

struct GoalInput: Equatable, Sendable {
    var kind: GoalKind
    var currentWeight: Double
    var goalWeight: Double
    /// kg per week, always positive. The kind decides the direction.
    var pace: Double
    /// Average kcal burned per day.
    var expenditure: Double
    var trainingDayCount: Int
    var trainingExtra: Double
}

struct GoalOutcome: Equatable, Sendable {
    /// Average kcal per day the goal asks for, before any safety floor.
    var averageNeeded: Double
    /// Rest-day maximum, rounded to 50 and never below the floor.
    var restDayMaximum: Double
    var trainingDayMaximum: Double
    /// Whole weeks until the goal weight. 0 when maintaining or already there.
    var weeks: Int
    /// The plan was lifted to the safety floor.
    var hitsFloor: Bool
}

enum GoalRule {
    /// kcal per day that a pace in kg per week comes to.
    static func dailyDifference(pace: Double) -> Double {
        max(0, pace) * PlanRule.kcalPerKg / 7
    }

    static func averageNeeded(_ input: GoalInput) -> Double {
        switch input.kind {
        case .loseWeight: input.expenditure - dailyDifference(pace: input.pace)
        case .maintain: input.expenditure
        case .buildMuscle: input.expenditure + dailyDifference(pace: input.pace)
        }
    }

    static func roundToFifty(_ value: Double) -> Double { (value / 50).rounded() * 50 }

    static func weeks(_ input: GoalInput) -> Int {
        guard input.kind != .maintain, input.pace > 0 else { return 0 }
        let distance: Double
        switch input.kind {
        case .loseWeight: distance = input.currentWeight - input.goalWeight
        default: distance = input.goalWeight - input.currentWeight
        }
        guard distance > 0 else { return 0 }
        // 2.1 ÷ 0.15 is 14.000000000000002 in floating point; that must stay 14 weeks.
        return Int(((distance / input.pace) - 1e-9).rounded(.up))
    }

    /// `floor` is the lowest rest-day maximum allowed for this person, see `SafetyRule.planFloor`.
    static func outcome(_ input: GoalInput, floor: Double = 0) -> GoalOutcome {
        let average = averageNeeded(input)
        let spread = input.trainingExtra * Double(input.trainingDayCount) / 7
        let wanted = roundToFifty(average - spread)
        let rest = max(wanted, floor)
        return GoalOutcome(
            averageNeeded: average,
            restDayMaximum: rest,
            trainingDayMaximum: rest + input.trainingExtra,
            weeks: weeks(input),
            hitsFloor: wanted <= floor && floor > 0
        )
    }
}
