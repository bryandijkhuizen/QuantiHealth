import Foundation

/// Training plans (docs/design/plans/PLANS_HANDOFF.md). Entirely separate from workouts/log
/// storage: a plan, its scheduled sessions and templates are never logged data. Nothing here
/// is written to Workout, StravaQueueItem, Apple Health or any sync path — only "Start workout
/// from this" or "Save as template" makes a copy, via the existing training-workout endpoints.
enum TrainingPlanType: String, Codable {
    case strength, running, hybrid
}

enum TrainingPlanStatus: String, Codable {
    case draft, scheduled, archived
}

enum PlanSource: String, Codable {
    case app, mcp
}

struct RunTarget: Codable, Hashable {
    var distanceKm: Double?
    var style: String
}

struct TrainingPlan: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var type: TrainingPlanType
    var weeksCount: Int
    var sessionsPerWeek: Int
    var progressionNote: String?
    var status: TrainingPlanStatus
    var source: PlanSource
    var sourceClient: String?
    var createdAt: Date
    var reviewedAt: Date?
    /// Flattened across every week — weeksCount * sessionsPerWeek entries. Each week can have
    /// its own exercises/targets (e.g. a lighter week 4); nothing here is computed from a
    /// "week 1 template", per the explicit per-week-content decision for this feature.
    var days: [PlanDay]

    /// A day with zero exercises isn't fleshed out yet; shown as the "DRAFT" badge detail
    /// alongside `status` on the Plans screen.
    var hasIncompleteDays: Bool { days.contains { $0.kind == .strength && $0.exercises.isEmpty } }

    func days(inWeek week: Int) -> [PlanDay] {
        days.filter { $0.week == week }.sorted { $0.index < $1.index }
    }
}

struct PlanDay: Codable, Identifiable, Hashable {
    let id: String
    var week: Int
    var index: Int
    var name: String
    var kind: TrainingPlanType
    var runTarget: RunTarget?
    var notes: String?
    var exercises: [PlannedExercise]
}

struct PlannedExercise: Codable, Identifiable, Hashable {
    let id: String
    var order: Int
    var exerciseName: String
    var targetSets: Int
    var repRangeLow: Int
    var repRangeHigh: Int?
    var targetRIR: Int?
    var notes: String?

    var repRangeLabel: String {
        if let repRangeHigh, repRangeHigh != repRangeLow { return "\(repRangeLow)–\(repRangeHigh)" }
        return "\(repRangeLow)"
    }
}

enum ScheduledSessionSource: Codable, Hashable {
    case plan(planId: String, dayId: String)
    case template(templateId: String)
    case adHocRun(name: String, target: RunTarget)
}

struct ScheduledSession: Codable, Identifiable, Hashable {
    let id: String
    var date: Date
    var weekNumber: Int
    var source: ScheduledSessionSource
    var notesOverride: String?
}

struct TrainingPlanTemplate: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var sourceLabel: String
    var kind: TrainingPlanType
    var runTarget: RunTarget?
    var exercises: [PlannedExercise]
    var createdAt: Date
}

struct TrainingPlanLibrary: Codable {
    var plans: [TrainingPlan] = []
    var sessions: [ScheduledSession] = []
    var templates: [TrainingPlanTemplate] = []
}
