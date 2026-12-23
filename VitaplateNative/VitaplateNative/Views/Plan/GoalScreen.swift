import SwiftUI

/// Your goal: lose, maintain or build, with a goal weight and a pace. It shows when you get there
/// and what you can eat on average, and advises a slower pace when this one is too fast.
struct GoalScreen: View {
    let profile: Profile
    let onDone: (PlanDraft) -> Void

    @State private var draft: PlanDraft
    @State private var editsProfile = false
    @Environment(VitaplateHealthKitService.self) private var health: VitaplateHealthKitService?

    init(draft: PlanDraft, profile: Profile, onDone: @escaping (PlanDraft) -> Void) {
        self.profile = profile
        self.onDone = onDone
        _draft = State(initialValue: draft)
    }

    private var year: Int { Calendar.current.component(.year, from: .now) }
    private var facts: PersonFacts { profile.facts }
    private var burn: Expenditure { health.expenditure(for: facts) }
    private var expenditure: Double { burn.kcal }
    private var floor: Double { facts.planFloor(in: year) }

    private var outcome: GoalOutcome {
        draft.outcome(currentWeight: facts.weightKg, expenditure: expenditure, floor: floor)
    }

    private var warning: SafetyRule.PaceWarning? {
        draft.kind == .maintain ? nil : SafetyRule.paceWarning(kind: draft.kind, pace: draft.pace, hitsFloor: outcome.hitsFloor)
    }

    var body: some View {
        VPDetailScreen(title: String(localized: "Your goal")) {
            VPSegment(
                String(localized: "Goal"),
                options: GoalKind.allCases.map { .init(value: $0, title: $0.title) },
                selection: Binding(
                    get: { draft.kind },
                    set: { draft.choose($0, currentWeight: facts.weightKg, minimumGoalWeight: facts.minimumGoalWeight) }
                )
            )
            weightNow
            if draft.kind != .maintain {
                goalWeight
                pace
            }
            meaning
            if let warning {
                VPNotice(title: String(localized: "Choose a slower pace."), message: text(for: warning))
            }
        } bar: {
            Button(String(localized: "Next: calories and macros")) {
                var result = draft
                // A new goal calculates the maximum again.
                result.maximumSetByHand = false
                result.follow(currentWeight: facts.weightKg, expenditure: expenditure, floor: floor)
                onDone(result)
            }
            .buttonStyle(.vpPrimary)
        }
        .navigationDestination(isPresented: $editsProfile) {
            ProfileScreen { editsProfile = false }
        }
    }

    private func weightOrigin(_ date: String) -> String {
        switch profile.shareable.weightSource {
        case .appleHealth: String(localized: "From Apple Health, \(date). Tap to change.")
        case .quantivita: String(localized: "From Quantivita, \(date). Tap to change.")
        case .vitaApp: String(localized: "From another Vita app, \(date). Tap to change.")
        case .typed: String(localized: "Entered on \(date). Tap to change.")
        }
    }

    private var weightNow: some View {
        Button { editsProfile = true } label: {
            VPCard {
                HStack(spacing: VPSpacing.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Weight now")).vpText(.bodyStrong)
                        Text(weightOrigin(profile.weightDate.formatted(.dateTime.day().month(.wide))))
                            .vpText(.small, color: VPColor.inkMuted)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: VPSpacing.xs)
                    Text("\(DisplayFormat.number(facts.weightKg, decimals: 1)) kg").vpText(.metric)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(String(localized: "Change your details"))
    }

    private var goalWeight: some View {
        let distance = abs(draft.goalWeight - facts.weightKg)
        let onTheWay = draft.kind == .loseWeight ? draft.goalWeight < facts.weightKg : draft.goalWeight > facts.weightKg
        return VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.m) {
                Text(String(localized: "Goal weight")).vpText(.cardTitle)
                VStack(spacing: VPSpacing.xs) {
                    VPNumberInput(
                        label: String(localized: "Goal weight"), value: $draft.goalWeight,
                        range: facts.minimumGoalWeight...300, step: 0.5, decimals: 1, alwaysShowsDecimals: true, unit: "kg"
                    )
                    Text(!onTheWay
                        ? String(localized: "You are there already")
                        : draft.kind == .loseWeight
                            ? String(localized: "\(DisplayFormat.number(distance, decimals: 1)) kg to lose")
                            : String(localized: "\(DisplayFormat.number(distance, decimals: 1)) kg to gain"))
                        .vpText(.small, color: VPColor.inkMuted)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var pace: some View {
        VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.m) {
                Text(String(localized: "Pace")).vpText(.cardTitle)
                VStack(spacing: VPSpacing.xs) {
                    VPNumberInput(
                        label: String(localized: "Pace per week"), value: $draft.pace,
                        range: 0.05...1.5, step: 0.05, decimals: 2, alwaysShowsDecimals: true, unit: "kg"
                    )
                    Text(String(localized: "a week")).vpText(.small, color: VPColor.inkMuted)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var meaning: some View {
        VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.s) {
                Text(String(localized: "What that means")).vpText(.cardTitle)
                if draft.kind != .maintain {
                    line(String(localized: "Goal reached"), reached)
                }
                line(String(localized: "Eat on average"), String(localized: "\(DisplayFormat.whole(max(outcome.averageNeeded, 0))) kcal a day"))
                Text(String(localized: "Based on the \(DisplayFormat.whole(expenditure)) kcal a day you burn, \(burn.sourceText)."))
                    .vpText(.small, color: VPColor.inkMuted)
            }
        }
    }

    private var reached: String {
        guard outcome.weeks > 0, let date = Calendar.current.date(byAdding: .weekOfYear, value: outcome.weeks, to: .now) else {
            return String(localized: "Now")
        }
        let day = date.formatted(.dateTime.day().month(.wide))
        return outcome.weeks == 1
            ? String(localized: "\(day), 1 week")
            : String(localized: "\(day), \(outcome.weeks) weeks")
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).vpText(.body, color: VPColor.inkMuted)
            Spacer(minLength: VPSpacing.xs)
            Text(value).vpText(.bodyStrong).multilineTextAlignment(.trailing)
        }
    }

    private func text(for warning: SafetyRule.PaceWarning) -> String {
        switch warning {
        case .gainingTooFast:
            String(localized: "Gaining faster than \(DisplayFormat.number(SafetyRule.maximumGainPace, decimals: 1)) kg a week is mostly fat.")
        case .losingTooFast:
            String(localized: "Losing faster than \(DisplayFormat.whole(SafetyRule.maximumLosePace)) kg a week is hard to keep up.")
        case .hitsFloor:
            String(localized: "At this pace the plan would go below the \(DisplayFormat.whole(floor)) kcal your body uses at rest. It stays at \(DisplayFormat.whole(floor)).")
        }
    }
}
