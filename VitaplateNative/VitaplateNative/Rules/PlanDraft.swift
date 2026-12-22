import Foundation

/// What the estimates need to know about a person. Until Apple Health is connected, the user fills this in.
struct PersonFacts: Equatable, Sendable {
    var weightKg: Double
    var heightCm: Double
    var birthYear: Int
    var sex: BiologicalSex
    var activity: ActivityLevel

    func age(in year: Int) -> Double { Double(max(0, year - birthYear)) }

    /// Energy at rest per day, Mifflin-St Jeor.
    func restingEnergy(in year: Int) -> Double {
        ExpenditureRule.mifflinStJeor(weightKg: weightKg, heightCm: heightCm, ageYears: age(in: year), sex: sex)
    }

    /// What this person burns per day. An estimate, and shown as one.
    func expenditure(in year: Int) -> Expenditure {
        ExpenditureRule.estimate(weightKg: weightKg, heightCm: heightCm, ageYears: age(in: year), sex: sex, activity: activity)
    }

    /// The plan never goes below this.
    func planFloor(in year: Int) -> Double { SafetyRule.planFloor(restingEnergy: restingEnergy(in: year)) }

    /// Lowest goal weight allowed, rounded up to 0.1 kg so the limit itself is never under a BMI of 18.5.
    var minimumGoalWeight: Double { (SafetyRule.minimumGoalWeight(heightCm: heightCm) * 10).rounded(.up) / 10 }
}

/// A plan while it is being changed: the goal and the numbers together, before anything is saved.
struct PlanDraft: Equatable, Sendable {
    var kind: GoalKind
    var goalWeight: Double
    /// kg per week, always positive.
    var pace: Double
    var settings: PlanSettings
    /// The user typed the maximum after the goal calculated it. That choice stays.
    var maximumSetByHand: Bool

    /// A first plan for someone: keep the weight, with protein and fat from body weight.
    static func starting(weightKg: Double) -> PlanDraft {
        func roundToFive(_ value: Double) -> Double { (value / 5).rounded() * 5 }
        return PlanDraft(
            kind: .maintain, goalWeight: weightKg, pace: 0.25,
            settings: PlanSettings(
                restDayMaximum: 0, trainingExtra: 200, trainingDays: [],
                proteinGrams: roundToFive(weightKg * 1.8), fatGrams: roundToFive(weightKg * 1.0)
            ),
            maximumSetByHand: false
        )
    }

    func goalInput(currentWeight: Double, expenditure: Double) -> GoalInput {
        GoalInput(
            kind: kind, currentWeight: currentWeight, goalWeight: goalWeight, pace: pace, expenditure: expenditure,
            trainingDayCount: settings.trainingDays.count, trainingExtra: settings.trainingExtra
        )
    }

    func outcome(currentWeight: Double, expenditure: Double, floor: Double) -> GoalOutcome {
        GoalRule.outcome(goalInput(currentWeight: currentWeight, expenditure: expenditure), floor: floor)
    }

    /// Lets the maximum follow the goal, the training days and the extra. A maximum set by hand stays.
    mutating func follow(currentWeight: Double, expenditure: Double, floor: Double) {
        guard !maximumSetByHand else { return }
        settings.restDayMaximum = outcome(currentWeight: currentWeight, expenditure: expenditure, floor: floor).restDayMaximum
    }

    mutating func setMaximum(_ value: Double) {
        guard value != settings.restDayMaximum else { return }
        settings.restDayMaximum = value
        maximumSetByHand = true
    }

    /// Switches the goal. A goal weight on the wrong side of the current weight moves to a sensible start.
    mutating func choose(_ newKind: GoalKind, currentWeight: Double, minimumGoalWeight: Double) {
        kind = newKind
        switch newKind {
        case .loseWeight:
            if goalWeight >= currentWeight { goalWeight = max(minimumGoalWeight, currentWeight - 5) }
            if pace > SafetyRule.maximumLosePace { pace = 0.5 }
        case .buildMuscle:
            if goalWeight <= currentWeight { goalWeight = currentWeight + 2 }
            if pace > SafetyRule.maximumGainPace { pace = 0.25 }
        case .maintain:
            goalWeight = currentWeight
        }
    }
}
