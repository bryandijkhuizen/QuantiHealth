import Foundation
import SwiftData

/// What the user told the app about themselves. There is one, and it stays on the device.
@Model
final class Profile {
    var weightKg: Double
    /// When the weight was entered or measured.
    var weightDate: Date
    var heightCm: Double
    var birthYear: Int
    var sexRaw: String
    var activityRaw: String
    /// True when the weight was read from Apple Health instead of typed.
    var weightFromHealth: Bool = false
    /// What is remembered for the shared Vita profile; see `ProfileSharing`.
    var sharingData: Data? = nil

    init(_ start: ShareableProfile) {
        weightKg = start.facts.weightKg
        weightDate = start.weightDate
        heightCm = start.facts.heightCm
        birthYear = start.facts.birthYear
        sexRaw = start.facts.sex.rawValue
        activityRaw = start.facts.activity.rawValue
        shareable = start
    }

    init(facts: PersonFacts, weightDate: Date = .now) {
        weightKg = facts.weightKg
        self.weightDate = weightDate
        heightCm = facts.heightCm
        birthYear = facts.birthYear
        sexRaw = facts.sex.rawValue
        activityRaw = facts.activity.rawValue
    }

    var facts: PersonFacts {
        get {
            PersonFacts(
                weightKg: weightKg, heightCm: heightCm, birthYear: birthYear,
                sex: BiologicalSex(rawValue: sexRaw) ?? .female,
                activity: ActivityLevel(rawValue: activityRaw) ?? .light
            )
        }
        set { shareable = ProfileShareRule.typing(newValue, into: shareable) }
    }

    /// The profile as sharing sees it. Setting it writes every part back.
    var shareable: ShareableProfile {
        get {
            ShareableProfile(
                facts: facts, weightDate: weightDate, weightFromHealth: weightFromHealth,
                sharing: sharingData.flatMap { try? JSONDecoder().decode(ProfileSharing.self, from: $0) } ?? ProfileSharing()
            )
        }
        set {
            weightKg = newValue.facts.weightKg
            heightCm = newValue.facts.heightCm
            birthYear = newValue.facts.birthYear
            sexRaw = newValue.facts.sex.rawValue
            activityRaw = newValue.facts.activity.rawValue
            weightDate = newValue.weightDate
            weightFromHealth = newValue.weightFromHealth
            sharingData = try? JSONEncoder().encode(newValue.sharing)
        }
    }
}

extension Profile {
    /// Takes the weight from Apple Health when it was measured after the one known here.
    func take(_ snapshot: HealthSnapshot) {
        guard let weight = snapshot.weightKg, let date = snapshot.weightDate, weight > 0, date > weightDate else { return }
        var next = shareable
        next.facts.weightKg = weight
        next.weightDate = date
        next.weightFromHealth = true
        next.sharing.weightFromQuantivita = false
        shareable = next
    }
}

extension Plan {
    /// The plan as a draft to change.
    func draft(currentWeight: Double) -> PlanDraft {
        PlanDraft(
            kind: goalKind, goalWeight: goalWeight ?? currentWeight, pace: pace > 0 ? pace : 0.25,
            settings: settings, maximumSetByHand: maximumSetByHand
        )
    }

    func apply(_ draft: PlanDraft) {
        restDayMaximum = draft.settings.restDayMaximum
        trainingExtra = draft.settings.trainingExtra
        trainingWeekdays = draft.settings.trainingDays.map(\.rawValue).sorted()
        proteinGrams = draft.settings.proteinGrams
        fatGrams = draft.settings.fatGrams
        goalKindRaw = draft.kind.rawValue
        goalWeight = draft.kind == .maintain ? nil : draft.goalWeight
        pace = draft.kind == .maintain ? 0 : draft.pace
        maximumSetByHand = draft.maximumSetByHand
    }
}

extension ModelContext {
    /// Saves a changed plan. It counts from today, so earlier days keep the plan they had.
    func savePlan(_ draft: PlanDraft, today: Date = .now, calendar: Calendar = .current) throws {
        let start = calendar.startOfDay(for: today)
        let plans = try fetch(FetchDescriptor<Plan>())
        if let sameDay = plans.first(where: { $0.effectiveFrom == start }) {
            sameDay.apply(draft)
        } else {
            let plan = Plan(effectiveFrom: start, settings: draft.settings, calendar: calendar)
            plan.apply(draft)
            insert(plan)
        }
        try save()
    }
}
