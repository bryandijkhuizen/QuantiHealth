import Foundation

enum SafetyRule {
    static let minimumBMI: Double = 18.5
    static let maximumLosePace: Double = 1.0
    static let maximumGainPace: Double = 0.5

    /// The plan never goes below the person's resting energy, rounded up to 50.
    static func planFloor(restingEnergy: Double) -> Double {
        (max(0, restingEnergy) / 50).rounded(.up) * 50
    }

    /// Lowest goal weight allowed: a BMI of 18.5.
    static func minimumGoalWeight(heightCm: Double) -> Double {
        let metres = heightCm / 100
        return minimumBMI * metres * metres
    }

    static func bmi(weightKg: Double, heightCm: Double) -> Double {
        let metres = heightCm / 100
        return metres > 0 ? weightKg / (metres * metres) : 0
    }

    enum PaceWarning: Equatable, Sendable {
        case losingTooFast, gainingTooFast, hitsFloor
    }

    /// When to show 'Choose a slower pace'.
    static func paceWarning(kind: GoalKind, pace: Double, hitsFloor: Bool) -> PaceWarning? {
        switch kind {
        case .loseWeight where pace > maximumLosePace: .losingTooFast
        case .buildMuscle where pace > maximumGainPace: .gainingTooFast
        default: hitsFloor ? .hitsFloor : nil
        }
    }
}
