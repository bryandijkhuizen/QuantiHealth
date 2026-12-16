import Foundation

/// Training plans (docs/design/plans/PLANS_HANDOFF.md). Entirely separate from workouts/log
/// storage: a plan, its scheduled sessions and templates are never logged data. Nothing here
/// is written to Workout, Apple Health or any sync path — only "Start workout
/// from this" or "Save as template" makes a copy, via the existing training-workout endpoints.
enum TrainingPlanType: String, Codable {
    case strength, running, hybrid, cycling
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
    /// Server bookkeeping (training-plans sync). All optional so older local files still decode.
    var revision: Int?
    var updatedAt: Date?
    var editedByUserAt: Date?
    /// Exercise names an AI assistant used that aren't in the user's logged exercises.
    var unmappedExercises: [String]?

    var isUnreviewedAIDraft: Bool { source == .mcp && reviewedAt == nil }

    /// A strength/hybrid day with zero exercises, or a running day with no target, isn't
    /// fleshed out yet; shown as the "DRAFT" badge detail alongside `status` on the Plans
    /// screen. Checked per-day-kind, not just `.strength`, so a Running or Hybrid plan left
    /// empty is flagged too.
    var hasIncompleteDays: Bool {
        days.contains { day in
            switch day.kind {
            case .strength, .hybrid: return day.exercises.isEmpty
            case .running, .cycling: return day.runTarget == nil
            }
        }
    }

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
    /// Change proposals from an AI assistant (via MCP), as the server last sent them. Optional so
    /// libraries saved before server sync still decode.
    var proposals: [PlanChangeProposal]?
    /// Plans deleted on this device that the server still has to forget.
    var deletedPlanIds: [String]?
    /// "Assistant may schedule reviewed plans" (You > Connections). Off by default; only this lets
    /// an AI assistant's schedule_plan apply directly to a plan the user has already reviewed —
    /// a plan that was never reviewed is never scheduled directly, regardless of this setting.
    var assistantMaySchedule: Bool?
}

/// An edit an AI assistant proposed for a plan the user owns or already reviewed. Nothing in the
/// plan changes until the user accepts it (services/quantivita-mcp/server/src/training-plans.js).
struct PlanChangeProposal: Codable, Identifiable, Hashable {
    let id: String
    var planId: String
    var baseRevision: Int
    var descriptions: [String]
    /// One entry per proposed change (a change can span several weeks); the index is what
    /// accept's `changeIndexes` refers to.
    var changeSummaries: [String]?
    var summary: String?
    var sourceClient: String?
    var createdAt: Date
    var status: String
    var warnings: [String]?
    var unmappedExercises: [String]?
    var undoAvailable: Bool?
    var acceptedAt: Date?

    var isOpen: Bool { status == "open" }
    var reviewItems: [String] { changeSummaries ?? descriptions }
}

/// GET/PUT /api/users/:accountId/training-plans. Dates are ISO-8601.
struct TrainingPlanSyncResponse: Codable {
    var plans: [TrainingPlan]
    var sessions: [ScheduledSession]
    var templates: [TrainingPlanTemplate]
    var proposals: [PlanChangeProposal]
    var conflicts: [String]?
    var assistantMaySchedule: Bool?

    var library: TrainingPlanLibrary {
        TrainingPlanLibrary(plans: plans, sessions: sessions, templates: templates, proposals: proposals, deletedPlanIds: nil, assistantMaySchedule: assistantMaySchedule)
    }
}

struct ScheduledSessionDisplay {
    var title: String
    var subtitle: String
    var kind: TrainingPlanType
}

extension TrainingPlanLibrary {
    func plan(withId id: String) -> TrainingPlan? { plans.first { $0.id == id } }

    func openProposal(forPlan planId: String) -> PlanChangeProposal? {
        (proposals ?? []).first { $0.planId == planId && $0.isOpen }
    }

    /// The latest accepted proposal for a plan that the server can still undo (24 hours).
    func undoableProposal(forPlan planId: String) -> PlanChangeProposal? {
        (proposals ?? []).filter { $0.planId == planId && !$0.isOpen && $0.undoAvailable == true }
            .max { ($0.acceptedAt ?? $0.createdAt) < ($1.acceptedAt ?? $1.createdAt) }
    }
    func template(withId id: String) -> TrainingPlanTemplate? { templates.first { $0.id == id } }

    func resolvedPlanDay(for session: ScheduledSession) -> (plan: TrainingPlan, day: PlanDay)? {
        guard case .plan(let planId, let dayId) = session.source,
              let plan = plan(withId: planId),
              let day = plan.days.first(where: { $0.id == dayId })
        else { return nil }
        return (plan, day)
    }

    /// Every session from today onward, earliest first.
    var upcomingSessions: [ScheduledSession] {
        let startOfToday = Calendar.current.startOfDay(for: .now)
        return sessions.filter { $0.date >= startOfToday }.sorted { $0.date < $1.date }
    }

    func sessions(forPlan planId: String) -> [ScheduledSession] {
        sessions.filter {
            if case .plan(let p, _) = $0.source { return p == planId }
            return false
        }
    }

    func sessions(on date: Date, calendar: Calendar = .current) -> [ScheduledSession] {
        let day = calendar.startOfDay(for: date)
        return sessions.filter { calendar.startOfDay(for: $0.date) == day }
    }

    func display(for session: ScheduledSession) -> ScheduledSessionDisplay {
        switch session.source {
        case .plan(let planId, let dayId):
            guard let plan = plan(withId: planId), let day = plan.days.first(where: { $0.id == dayId }) else {
                return ScheduledSessionDisplay(title: "Planned session", subtitle: "", kind: .strength)
            }
            let count = day.exercises.count
            let subtitle = day.kind == .running || day.kind == .cycling
                ? "\(plan.name) · week \(day.week)"
                : "\(plan.name) · week \(day.week) · \(count) exercise\(count == 1 ? "" : "s")"
            return ScheduledSessionDisplay(title: day.name, subtitle: subtitle, kind: day.kind)
        case .template(let templateId):
            guard let template = template(withId: templateId) else {
                return ScheduledSessionDisplay(title: "Template session", subtitle: "", kind: .strength)
            }
            return ScheduledSessionDisplay(
                title: template.name,
                subtitle: "Template · \(template.exercises.count) exercise\(template.exercises.count == 1 ? "" : "s")",
                kind: template.kind
            )
        case .adHocRun(let name, let target):
            return ScheduledSessionDisplay(title: name, subtitle: target.style, kind: .running)
        }
    }
}
