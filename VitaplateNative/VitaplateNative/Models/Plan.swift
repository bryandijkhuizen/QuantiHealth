import Foundation
import SwiftData

/// A plan counts from `effectiveFrom`. Changing the plan inserts a new one from today,
/// so older days keep their own maximum.
@Model
final class Plan {
    @Attribute(.unique) var id: UUID
    /// Start of the first day this plan counts for.
    var effectiveFrom: Date
    var restDayMaximum: Double
    var trainingExtra: Double
    /// ISO weekdays, Monday is 1.
    var trainingWeekdays: [Int]
    var proteinGrams: Double
    var fatGrams: Double

    var goalKindRaw: String
    var goalWeight: Double?
    /// kg per week.
    var pace: Double
    /// The user set the maximum by hand after the goal calculated it. That choice stays.
    var maximumSetByHand: Bool

    init(
        id: UUID = UUID(), effectiveFrom: Date, settings: PlanSettings, goalKind: GoalKind = .maintain,
        goalWeight: Double? = nil, pace: Double = 0, maximumSetByHand: Bool = false, calendar: Calendar = .current
    ) {
        self.id = id
        self.effectiveFrom = calendar.startOfDay(for: effectiveFrom)
        self.restDayMaximum = settings.restDayMaximum
        self.trainingExtra = settings.trainingExtra
        self.trainingWeekdays = settings.trainingDays.map(\.rawValue).sorted()
        self.proteinGrams = settings.proteinGrams
        self.fatGrams = settings.fatGrams
        self.goalKindRaw = goalKind.rawValue
        self.goalWeight = goalWeight
        self.pace = pace
        self.maximumSetByHand = maximumSetByHand
    }

    var goalKind: GoalKind { GoalKind(rawValue: goalKindRaw) ?? .maintain }

    var settings: PlanSettings {
        PlanSettings(
            restDayMaximum: restDayMaximum, trainingExtra: trainingExtra,
            trainingDays: Set(trainingWeekdays.compactMap(Weekday.init(rawValue:))),
            proteinGrams: proteinGrams, fatGrams: fatGrams
        )
    }
}

extension Collection where Element == Plan {
    /// The plan that applies on a day, or `nil` when there was no plan yet.
    func plan(for day: Date, calendar: Calendar = .current) -> Plan? {
        PlanHistory.plan(for: calendar.startOfDay(for: day), in: Array(self)) { $0.effectiveFrom }
    }
}
