import Foundation

// Training plans as the server stores them (services/quantivita-mcp/server/src/training-plans.js).
// A plan, its calendar and templates are never logged training: only "Start workout" makes a
// workout, as a copy. Cleared optional fields are sent as null, because the server keeps its own
// value for a field that is left out.

enum TrainingPlanType: String, Codable, CaseIterable, Identifiable {
    case strength, running, cycling, hybrid
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var isEndurance: Bool { self == .running || self == .cycling }
    var systemImage: String {
        switch self {
        case .strength: return "dumbbell"
        case .running: return "figure.run"
        case .cycling: return "bicycle"
        case .hybrid: return "figure.mixed.cardio"
        }
    }
}

enum TrainingPlanStatus: String, Codable { case draft, scheduled, archived }
enum PlanSource: String, Codable { case app, mcp }

struct RunTarget: Codable, Hashable {
    var distanceKm: Double?
    var style: String
    var durationMin: Double? = nil
    var paceMin: String? = nil
    var paceMax: String? = nil
    var hrMax: Int? = nil
    var powerWMin: Int? = nil
    var powerWMax: Int? = nil
    var description: String? = nil
    var indoor: Bool? = nil
    var platform: String? = nil
    var structure: [PlanSegment]? = nil

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(distanceKm, forKey: .distanceKm)
        try container.encode(style, forKey: .style)
        try container.encode(durationMin, forKey: .durationMin)
        try container.encode(paceMin, forKey: .paceMin)
        try container.encode(paceMax, forKey: .paceMax)
        try container.encode(hrMax, forKey: .hrMax)
        try container.encode(powerWMin, forKey: .powerWMin)
        try container.encode(powerWMax, forKey: .powerWMax)
        try container.encode(description, forKey: .description)
        try container.encode(indoor, forKey: .indoor)
        try container.encode(platform, forKey: .platform)
        try container.encode(structure, forKey: .structure)
    }

    /// "8 km" or "60 min", whichever is the goal.
    var amount: String? {
        if let distanceKm { return PlanSegment.number(distanceKm) + " km" }
        return durationMin.map { PlanSegment.number($0) + " min" }
    }

    /// "8 km · Zone 2".
    var shortSummary: String { [amount, style.isEmpty ? nil : style].compactMap { $0 }.joined(separator: " · ") }

    /// "6:20–6:30 /km", "85–110 W", "HR < 150": whichever targets are set.
    var targetLabels: [String] {
        [PlanSegment.range(paceMin, paceMax).map { "\($0) /km" },
         PlanSegment.range(powerWMin.map(String.init), powerWMax.map(String.init)).map { "\($0) W" },
         hrMax.map { "HR < \($0)" }].compactMap { $0 }
    }
}

/// One step of a structured run or ride: warmup, work, recovery, cooldown, or a repeat of steps.
struct PlanSegment: Codable, Hashable {
    var kind: String
    var distanceKm: Double?
    var durationMin: Double?
    var paceMin: String?
    var paceMax: String?
    var hrMax: Int?
    var powerWMin: Int?
    var powerWMax: Int?
    var notes: String?
    var repeatCount: Int?
    var segments: [PlanSegment]?

    enum CodingKeys: String, CodingKey {
        case kind, distanceKm, durationMin, paceMin, paceMax, hrMax, powerWMin, powerWMax, notes, segments
        case repeatCount = "repeat"
    }

    static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }

    static func range(_ low: String?, _ high: String?) -> String? {
        if let low, let high, low != high { return "\(low)–\(high)" }
        return low ?? high
    }

    var kindLabel: String {
        switch kind {
        case "warmup": return "Warm-up"
        case "work": return "Work"
        case "recovery": return "Recovery"
        case "cooldown": return "Cool-down"
        default: return kind.capitalized
        }
    }

    /// "2 km @ 5:10 /km".
    var summary: String {
        [distanceKm.map { Self.number($0) + " km" }, durationMin.map { Self.number($0) + " min" },
         Self.range(paceMin, paceMax).map { "@ \($0) /km" },
         Self.range(powerWMin.map(String.init), powerWMax.map(String.init)).map { "@ \($0) W" },
         hrMax.map { "· HR < \($0)" }].compactMap { $0 }.joined(separator: " ")
    }

    /// Repeats written out as plain steps, for drawing the bar.
    static func flattened(_ segments: [PlanSegment]) -> [PlanSegment] {
        segments.flatMap { segment -> [PlanSegment] in
            guard segment.kind == "repeat", let inner = segment.segments else { return [segment] }
            return Array(repeating: inner, count: min(100, max(1, segment.repeatCount ?? 1))).flatMap { $0 }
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

    /// A strength day without exercises or a run without a target is not filled in yet.
    var hasIncompleteDays: Bool { days.contains(where: \.isIncomplete) }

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
    var runTarget: RunTarget?
    var notes: String?
    var exercises: [PlannedExercise]
    /// mon…sun; scheduling puts the day on that weekday.
    var weekday: String? = nil

    static let weekdayKeys = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    /// 0 = Monday … 6 = Sunday.
    var weekdayIndex: Int? { weekday.flatMap { Self.weekdayKeys.firstIndex(of: $0) } }

    var isIncomplete: Bool {
        switch kind {
        case .strength: return exercises.isEmpty
        case .hybrid: return exercises.isEmpty && runTarget == nil
        case .running, .cycling: return runTarget == nil
        }
    }

    var summary: String {
        let count = "\(exercises.count) exercise\(exercises.count == 1 ? "" : "s")"
        if kind.isEndurance { return runTarget?.shortSummary ?? "No target yet" }
        return [exercises.isEmpty && runTarget != nil ? nil : count, runTarget?.shortSummary].compactMap { $0 }.joined(separator: " · ")
    }

    /// The same training as a new day, with ids of its own.
    func copy(week: Int, index: Int? = nil) -> PlanDay {
        PlanDay(id: UUID().uuidString, week: week, index: index ?? self.index, name: name, kind: kind, runTarget: runTarget,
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
    case adHocRun(name: String, target: RunTarget)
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
    var runTarget: RunTarget?
    var exercises: [PlannedExercise]
    var createdAt: Date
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
    var kind: TrainingPlanType
    var runTarget: RunTarget?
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
                return PlannedTraining(title: "Planned session", subtitle: "", kind: .strength, exercises: [])
            }
            result = PlannedTraining(title: day.name, subtitle: "\(plan.name) · week \(day.week)", kind: day.kind, runTarget: day.runTarget,
                                     exercises: day.exercises.sorted { $0.order < $1.order }, notes: day.notes, planId: planId)
        case let .template(templateId):
            guard let template = templates.first(where: { $0.id == templateId }) else {
                return PlannedTraining(title: "Template session", subtitle: "This template was deleted", kind: .strength, exercises: [])
            }
            result = PlannedTraining(title: template.name, subtitle: "Template", kind: template.kind, runTarget: template.runTarget,
                                     exercises: template.exercises.sorted { $0.order < $1.order })
        case let .adHocRun(name, target):
            result = PlannedTraining(title: name, subtitle: "Run", kind: .running, runTarget: target, exercises: [])
        }
        if let note = session.notesOverride, !note.isEmpty { result.notes = note }
        return result
    }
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
