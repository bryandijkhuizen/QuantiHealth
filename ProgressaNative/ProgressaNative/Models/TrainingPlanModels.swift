import Foundation

// Training plans as the server stores them (services/quantivita-mcp/server/src/training-plans.js).
// A plan, its calendar and templates are never logged training: only "Start workout" makes a
// workout, as a copy. Cleared optional fields are sent as null, because the server keeps its own
// value for a field that is left out.

//
// Progressa shows strength training only. The library is shared with Quantivita, so runs and rides
// in it are kept exactly as they came and only left out of what is on screen: `strengthOnly`.

/// Any text, because a kind this version does not know has to survive a save.
struct TrainingPlanType: RawRepresentable, Codable, Hashable {
    let rawValue: String
    static let strength = TrainingPlanType(rawValue: "strength")
}

enum TrainingPlanStatus: String, Codable { case draft, scheduled, archived }
enum PlanSource: String, Codable { case app, mcp }

/// JSON that Progressa keeps but does not read, such as the target of a run.
enum KeptJSON: Codable, Hashable {
    case text(String), whole(Int), number(Double), flag(Bool), list([KeptJSON]), object([String: KeptJSON]), null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .flag(value) }
        else if let value = try? container.decode(Int.self) { self = .whole(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .text(value) }
        else if let value = try? container.decode([KeptJSON].self) { self = .list(value) }
        // Version 2.9.0 stored empty fields as null; the server leaves them out.
        else { self = .object(try container.decode([String: KeptJSON].self).filter { $0.value != .null }) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .text(value): try container.encode(value)
        case let .whole(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .flag(value): try container.encode(value)
        case let .list(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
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
    /// Every week has its own days: week 4 can be lighter than week 1.
    var days: [PlanDay]
    var revision: Int?
    var updatedAt: Date?
    var editedByUserAt: Date?
    /// Exercise names an assistant used that the user never logged.
    var unmappedExercises: [String]?
    /// Monday the assistant suggested (YYYY-MM-DD), and plans this one replaces once kept or scheduled.
    var startDate: String? = nil
    var replacesPlanIds: [String]? = nil

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(type, forKey: .type)
        try container.encode(weeksCount, forKey: .weeksCount)
        try container.encode(sessionsPerWeek, forKey: .sessionsPerWeek)
        try container.encode(progressionNote, forKey: .progressionNote)
        try container.encode(status, forKey: .status)
        try container.encode(source, forKey: .source)
        try container.encodeIfPresent(sourceClient, forKey: .sourceClient)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(reviewedAt, forKey: .reviewedAt)
        try container.encode(days, forKey: .days)
        try container.encodeIfPresent(revision, forKey: .revision)
        try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(editedByUserAt, forKey: .editedByUserAt)
        try container.encodeIfPresent(unmappedExercises, forKey: .unmappedExercises)
        try container.encodeIfPresent(startDate, forKey: .startDate)
        try container.encodeIfPresent(replacesPlanIds, forKey: .replacesPlanIds)
    }

    var needsReview: Bool { source == .mcp && reviewedAt == nil }
    var author: String { sourceClient ?? "an AI assistant" }

    /// A day without exercises is not filled in yet.
    var hasIncompleteDays: Bool { days.contains(where: \.exercises.isEmpty) }

    func days(inWeek week: Int) -> [PlanDay] {
        days.filter { $0.week == week }.sorted { $0.index < $1.index }
    }

    /// The part of a plan the user can change; the rest is the server's bookkeeping.
    func hasSameContent(as other: TrainingPlan) -> Bool {
        name == other.name && type == other.type && weeksCount == other.weeksCount && sessionsPerWeek == other.sessionsPerWeek
            && progressionNote == other.progressionNote && status == other.status && days == other.days
            && (reviewedAt == nil) == (other.reviewedAt == nil)
    }
}

struct PlanDay: Codable, Identifiable, Hashable {
    let id: String
    var week: Int
    var index: Int
    var name: String
    var kind: TrainingPlanType
    /// Of a run or ride, or the run after the exercises of a mixed day. Never shown.
    var runTarget: KeptJSON?
    var notes: String?
    var exercises: [PlannedExercise]
    /// mon…sun; scheduling puts the day on that weekday.
    var weekday: String? = nil

    static let weekdayKeys = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    /// 0 = Monday … 6 = Sunday.
    var weekdayIndex: Int? { weekday.flatMap { Self.weekdayKeys.firstIndex(of: $0) } }

    /// Exercises always count, whatever the day is called.
    var hasStrength: Bool { kind == .strength || !exercises.isEmpty }

    var summary: String { exercises.isEmpty ? "No exercises yet" : "\(exercises.count) exercise\(exercises.count == 1 ? "" : "s")" }

    /// The same strength training as a new day, with ids of its own.
    func copy(week: Int, index: Int? = nil) -> PlanDay {
        PlanDay(id: UUID().uuidString, week: week, index: index ?? self.index, name: name, kind: .strength, runTarget: nil,
                notes: notes, exercises: exercises.map { $0.copy() }, weekday: weekday)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(week, forKey: .week)
        try container.encode(index, forKey: .index)
        try container.encode(name, forKey: .name)
        try container.encode(kind, forKey: .kind)
        try container.encode(runTarget, forKey: .runTarget)
        try container.encode(notes, forKey: .notes)
        try container.encode(exercises, forKey: .exercises)
        try container.encode(weekday, forKey: .weekday)
    }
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
    var targetLabel: String { "\(targetSets) × \(repRangeLabel)" + (targetRIR.map { " · RIR \($0)" } ?? "") }

    func copy() -> PlannedExercise {
        PlannedExercise(id: UUID().uuidString, order: order, exerciseName: exerciseName, targetSets: targetSets,
                        repRangeLow: repRangeLow, repRangeHigh: repRangeHigh, targetRIR: targetRIR, notes: notes)
    }
}

enum ScheduledSessionSource: Codable, Hashable {
    case plan(planId: String, dayId: String)
    case template(templateId: String)
    /// A loose run from an earlier version. Never shown.
    case adHocRun(name: String, target: KeptJSON)
}

struct ScheduledSession: Codable, Identifiable, Hashable {
    let id: String
    var date: Date
    var weekNumber: Int
    var source: ScheduledSessionSource
    var notesOverride: String?

    var planId: String? {
        if case let .plan(planId, _) = source { return planId }
        return nil
    }
}

struct TrainingPlanTemplate: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var sourceLabel: String
    var kind: TrainingPlanType
    var runTarget: KeptJSON?
    var exercises: [PlannedExercise]
    var createdAt: Date

    var hasStrength: Bool { kind == .strength || !exercises.isEmpty }
}

/// An edit an assistant proposed for a plan the user owns or reviewed. Nothing in the plan
/// changes until the user accepts it.
struct PlanChangeProposal: Codable, Identifiable, Hashable {
    let id: String
    var planId: String
    var baseRevision: Int
    var descriptions: [String]
    /// One entry per change; its position is what accept's `changeIndexes` refers to.
    var changeSummaries: [String]?
    /// Per change the kinds of the days it touches, before and after; empty for the whole plan. Older servers leave it out.
    var changeKinds: [[String]]?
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
    var author: String { sourceClient ?? "An AI assistant" }

    /// Warnings start with the position in the assistant's request, which says nothing to the user.
    var readableWarnings: [String] {
        var seen = Set<String>()
        return (warnings ?? []).map { warning in
            let text = warning.replacingOccurrences(of: #"^changes\[\d+\]\s*(\([a-z_]+\))?:?\s*"#, with: "", options: .regularExpression)
            return text.prefix(1).uppercased() + text.dropFirst()
        }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

struct TrainingPlanLibrary: Codable, Equatable {
    var plans: [TrainingPlan] = []
    var sessions: [ScheduledSession] = []
    var templates: [TrainingPlanTemplate] = []
    var proposals: [PlanChangeProposal] = []
    /// Only this lets an assistant schedule a plan the user already reviewed without asking.
    var assistantMaySchedule = false
}

/// What to show or start for one calendar entry, whatever it came from.
struct PlannedTraining: Hashable {
    var title: String
    var subtitle: String
    var exercises: [PlannedExercise]
    var notes: String?
    var planId: String?
}

extension TrainingPlanLibrary {
    func plan(_ id: String) -> TrainingPlan? { plans.first { $0.id == id } }

    func openProposal(forPlan planId: String) -> PlanChangeProposal? {
        proposals.first { $0.planId == planId && $0.isOpen }
    }

    /// The latest accepted proposal the server can still undo (24 hours).
    func undoableProposal(forPlan planId: String) -> PlanChangeProposal? {
        proposals.filter { $0.planId == planId && !$0.isOpen && $0.undoAvailable == true }
            .max { ($0.acceptedAt ?? $0.createdAt) < ($1.acceptedAt ?? $1.createdAt) }
    }

    func sessions(forPlan planId: String) -> [ScheduledSession] {
        sessions.filter { $0.planId == planId }.sorted { $0.date < $1.date }
    }

    func sessions(on date: Date, calendar: Calendar = .current) -> [ScheduledSession] {
        sessions.filter { calendar.isDate($0.date, inSameDayAs: date) }
    }

    func upcomingSessions(from now: Date = .now, calendar: Calendar = .current) -> [ScheduledSession] {
        sessions.filter { $0.date >= calendar.startOfDay(for: now) }.sorted { $0.date < $1.date }
    }

    func training(for session: ScheduledSession) -> PlannedTraining {
        var result: PlannedTraining
        switch session.source {
        case let .plan(planId, dayId):
            guard let plan = plan(planId), let day = plan.days.first(where: { $0.id == dayId }) else {
                return PlannedTraining(title: "Planned session", subtitle: "", exercises: [])
            }
            result = PlannedTraining(title: day.name, subtitle: "\(plan.name) · week \(day.week)",
                                     exercises: day.exercises.sorted { $0.order < $1.order }, notes: day.notes, planId: planId)
        case let .template(templateId):
            guard let template = templates.first(where: { $0.id == templateId }) else {
                return PlannedTraining(title: "Template session", subtitle: "This template was deleted", exercises: [])
            }
            result = PlannedTraining(title: template.name, subtitle: "Template",
                                     exercises: template.exercises.sorted { $0.order < $1.order })
        case let .adHocRun(name, _):
            result = PlannedTraining(title: name, subtitle: "", exercises: [])
        }
        if let note = session.notesOverride, !note.isEmpty { result.notes = note }
        return result
    }
}

// MARK: Strength only

extension TrainingPlan {
    /// What Progressa shows of a plan; nil when there is no strength in it. Only for the screen:
    /// saving this would drop the runs and rides.
    var strengthPart: TrainingPlan? {
        let shown = days.filter(\.hasStrength)
        guard !shown.isEmpty || (days.isEmpty && type == .strength) else { return nil }
        var plan = self
        plan.type = .strength
        plan.days = shown.map { day in
            var day = day
            day.kind = .strength; day.runTarget = nil
            return day
        }
        if shown.count != days.count { plan.updateSessionsPerWeek() }
        return plan
    }

    /// Runs or rides after this week that Progressa does not show.
    func hasHiddenTraining(afterWeek week: Int = 0) -> Bool { days.contains { $0.week > week && (!$0.hasStrength || $0.runTarget != nil) } }
}

extension TrainingPlanLibrary {
    var strengthOnly: TrainingPlanLibrary {
        var result = self
        result.plans = plans.compactMap(\.strengthPart)
        result.templates = templates.filter(\.hasStrength).map { template in
            var template = template
            template.kind = .strength; template.runTarget = nil
            return template
        }
        let hiddenPlans = Set(plans.map(\.id)).subtracting(result.plans.map(\.id))
        let hiddenDays = Set(plans.flatMap { plan in plan.days.filter { !$0.hasStrength }.map { [plan.id, $0.id] } })
        let hiddenTemplates = Set(templates.filter { !$0.hasStrength }.map(\.id))
        result.sessions = sessions.filter { session in
            switch session.source {
            case let .plan(planId, dayId): return !hiddenPlans.contains(planId) && !hiddenDays.contains([planId, dayId])
            case let .template(templateId): return !hiddenTemplates.contains(templateId)
            case .adHocRun: return false
            }
        }
        result.proposals = proposals.filter { proposal in
            !hiddenPlans.contains(proposal.planId) && (proposal.reviewItems.isEmpty || hiddenChanges(in: proposal).count < proposal.reviewItems.count)
        }
        return result
    }

    /// The changes of a proposal that are only about runs or rides. The server gives the kinds of the
    /// days; where those do not settle it, it is read from the lines, which name the day. A line that
    /// names no such day is shown.
    func hiddenChanges(in proposal: PlanChangeProposal) -> Set<Int> {
        guard let summaries = proposal.changeSummaries, let plan = plan(proposal.planId) else { return [] }
        func labels(_ days: [PlanDay]) -> [String] { days.flatMap { ["Week \($0.week) · \($0.name): ", "Week \($0.week): remove day \"\($0.name)\""] } }
        let isEndurance: (String) -> Bool = { $0 == "running" || $0 == "cycling" }
        // A run or ride with exercises is on the screen as a strength day.
        let shownEndurance = labels(plan.days.filter { $0.hasStrength && isEndurance($0.kind.rawValue) })
        let shown = labels(plan.days.filter(\.hasStrength)), hidden = labels(plan.days.filter { !$0.hasStrength })
        return Set(summaries.indices.filter { index in
            let lines = summaries[index].split(separator: "\n")
            if let kinds = proposal.changeKinds, kinds.indices.contains(index) {
                if kinds[index].contains(TrainingPlanType.strength.rawValue) { return false }
                if !kinds[index].isEmpty, kinds[index].allSatisfy(isEndurance) {
                    return !lines.contains { line in shownEndurance.contains { line.hasPrefix($0) } }
                }
            }
            return !lines.isEmpty && lines.allSatisfy { line in hidden.contains { line.hasPrefix($0) } && !shown.contains { line.hasPrefix($0) } }
        })
    }

    /// Whether everything planned on this day is a run or ride.
    func hidesEverything(on date: Date, shown: TrainingPlanLibrary) -> Bool { !sessions(on: date).isEmpty && shown.sessions(on: date).isEmpty }
}

/// Spreads a plan over the calendar.
enum PlanScheduler {
    static func weekdayIndex(_ date: Date, calendar: Calendar) -> Int { (calendar.component(.weekday, from: date) + 5) % 7 }

    /// The weekdays the plan itself fixes, or nil when any day has none.
    static func fixedWeekdays(_ plan: TrainingPlan) -> Set<Int>? {
        let indexes = plan.days.compactMap(\.weekdayIndex)
        return plan.days.isEmpty || indexes.count != plan.days.count ? nil : Set(indexes)
    }

    static func defaultWeekdays(count: Int) -> Set<Int> {
        let n = min(max(count, 1), 7)
        return Set((0..<n).map { Int((Double($0) * 7 / Double(n)).rounded()) % 7 })
    }

    /// Days with a weekday land on it, counted from the week of the start date; anything before the
    /// start date is left out. Otherwise the days follow each other on the chosen weekdays, and
    /// `busy` days are skipped.
    static func sessions(
        for plan: TrainingPlan, start: Date, weekdays: Set<Int>, busy: (Date) -> Bool = { _ in false }, calendar: Calendar = .current
    ) -> [ScheduledSession] {
        let first = calendar.startOfDay(for: start)
        func session(_ day: PlanDay, _ date: Date) -> ScheduledSession {
            ScheduledSession(id: UUID().uuidString, date: date, weekNumber: day.week, source: .plan(planId: plan.id, dayId: day.id))
        }
        let ordered = plan.days.sorted { ($0.week, $0.index) < ($1.week, $1.index) }
        if fixedWeekdays(plan) != nil {
            guard let monday = calendar.date(byAdding: .day, value: -weekdayIndex(first, calendar: calendar), to: first) else { return [] }
            return ordered.compactMap { day in
                guard let weekday = day.weekdayIndex,
                      let date = calendar.date(byAdding: .day, value: (day.week - 1) * 7 + weekday, to: monday), date >= first else { return nil }
                return session(day, date)
            }
        }
        guard !weekdays.isEmpty else { return [] }
        var result: [ScheduledSession] = []
        for offset in 0..<2_000 where result.count < ordered.count {
            guard let date = calendar.date(byAdding: .day, value: offset, to: first) else { break }
            if weekdays.contains(weekdayIndex(date, calendar: calendar)), !busy(date) { result.append(session(ordered[result.count], date)) }
        }
        return result
    }
}

/// Turns a planned exercise into sets to log.
enum PlannedWorkout {
    static func sameName(_ left: String, _ right: String) -> Bool { normalized(left) == normalized(right) }

    private static func normalized(_ name: String) -> String {
        name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The planned number of sets, at the low end of the rep range, with the weights of last time.
    static func sets(for planned: PlannedExercise, previous: [ProgressaSetInput]) -> [ProgressaSetInput] {
        let weights = previous.filter { !$0.isWarmup }.map(\.weightKg)
        return (0..<min(max(planned.targetSets, 1), 20)).map { index in
            ProgressaSetInput(
                weightKg: weights.isEmpty ? nil : weights[min(index, weights.count - 1)], reps: max(planned.repRangeLow, 1),
                rir: planned.targetRIR.flatMap { (0...10).contains($0) ? Double($0) : nil }
            )
        }
    }
}

struct LinkedPlan: Identifiable, Equatable { let id: String }
