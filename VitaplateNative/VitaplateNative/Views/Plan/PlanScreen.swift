import SwiftData
import SwiftUI

/// Plan: the maximum on rest days, the training days with their extra, and the macros.
/// Nothing counts until 'Save plan', and a saved change counts from today.
struct PlanScreen: View {
    /// True when Welcome sent the user here to set up a plan: About you first, then Goal.
    @Binding var setup: Bool
    @State private var inSetup = false
    @Environment(VitaplateHealthKitService.self) private var health: VitaplateHealthKitService?
    @Environment(VitaplateAccount.self) private var account: VitaplateAccount?
    @Query private var plans: [Plan]
    @Query private var profiles: [Profile]
    @Query private var slots: [MealSlot]
    @Environment(\.modelContext) private var context

    /// The plan while it is being changed. `nil` when it is as saved.
    @State private var edited: PlanDraft?
    @State private var route: Route?

    private enum Route: Hashable { case profile, goal, meals }

    private var today: Date { Calendar.current.startOfDay(for: .now) }
    private var year: Int { Calendar.current.component(.year, from: .now) }
    private var savedPlan: Plan? { plans.plan(for: today) }

    var body: some View {
        NavigationStack {
            Group {
                if let profile = profiles.first {
                    editor(profile)
                } else {
                    VPScreen(title: String(localized: "Plan")) {
                        VPCard {
                            VStack(alignment: .leading, spacing: VPSpacing.m) {
                                VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                                    Text(String(localized: "No plan yet")).vpText(.cardTitle)
                                    Text(String(localized: "A plan gives you one maximum for the day and three macros. It starts with an estimate of what you burn. Logging works without one."))
                                        .vpText(.body, color: VPColor.inkMuted)
                                }
                                Button(String(localized: "Make your plan")) { route = .profile }.buttonStyle(.vpPrimary)
                            }
                        }
                    }
                }
            }
            .navigationDestination(item: $route) { route in
                switch route {
                case .profile:
                    ProfileScreen { self.route = inSetup ? .goal : nil }
                case .goal:
                    if let profile = profiles.first {
                        GoalScreen(draft: draft(profile), profile: profile) { result in
                            edited = result
                            inSetup = false
                            self.route = nil
                        }
                    }
                case .meals:
                    MealsScreen(day: today)
                }
            }
            .onAppear {
                guard setup else { return }
                setup = false
                inSetup = true
                route = profiles.isEmpty ? .profile : .goal
            }
        }
    }

    /// The saved plan, or a first one calculated for this person.
    private func saved(_ profile: Profile) -> PlanDraft {
        let facts = profile.facts
        if let savedPlan { return savedPlan.draft(currentWeight: facts.weightKg) }
        var first = PlanDraft.starting(weightKg: facts.weightKg)
        first.follow(currentWeight: facts.weightKg, expenditure: health.expenditure(for: facts).kcal, floor: facts.planFloor(in: year))
        return first
    }

    private func draft(_ profile: Profile) -> PlanDraft { edited ?? saved(profile) }

    private func editor(_ profile: Profile) -> some View {
        let facts = profile.facts
        let burn = health.expenditure(for: facts)
        let expenditure = burn.kcal
        let floor = facts.planFloor(in: year)
        let draft = draft(profile)
        let hasChanges = savedPlan == nil || draft != saved(profile)

        // Changes the draft. The maximum follows along unless it was set by hand.
        func change(_ edit: (inout PlanDraft) -> Void) {
            var next = draft
            edit(&next)
            next.follow(currentWeight: facts.weightKg, expenditure: expenditure, floor: floor)
            edited = next
        }

        return VPScreen(title: String(localized: "Plan")) {
            if let account, let proposal = account.proposal {
                ProposalCard(
                    proposal: proposal, current: savedPlan?.settings, floor: floor, isBusy: account.isBusy,
                    accept: {
                        // The plan changes on this iPhone first; the server then hears it was accepted.
                        try? context.savePlan(SyncRule.accepting(proposal, into: saved(profile)))
                        edited = nil
                        Task { _ = await account.answer(proposal, accept: true) }
                    },
                    dismiss: { Task { _ = await account.answer(proposal, accept: false) } }
                )
            }
            goalCard(draft, facts: facts, expenditure: expenditure, floor: floor)
            maximumCard(draft, burn: burn, floor: floor) { value in
                change { $0.setMaximum(value) }
            }
            trainingCard(draft, change: change)
            macrosCard(draft, weight: facts.weightKg, change: change)
            link(
                String(localized: "Meals in your day"),
                slots.filter(\.isEnabled).map(\.kind).sorted { $0.position < $1.position }
                    .map(\.title).joined(separator: ", ").lowercased().capitalizedFirst
            ) { route = .meals }
            HealthCard()
            AccountCard()
            VPCard {
                VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                    Text(String(localized: "Your data")).vpText(.bodyStrong)
                    Text(String(localized: "What you log stays on this iPhone, and in Apple Health if you connect it. A search or a scanned barcode goes to Open Food Facts."))
                        .vpText(.small, color: VPColor.inkMuted)
                    Text(account?.isConnected == true
                        ? String(localized: "You connected your account, so your plan and what you log also go to the Quantivita server, where an assistant you linked can read them. Disconnect removes them there. Weight, height, age and sex from About you are shared with your other Vita apps, and stay for those apps after you disconnect.")
                        : String(localized: "Nothing goes to a server unless you connect your account above."))
                        .vpText(.small, color: VPColor.inkMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            Text(String(localized: "This is an estimate. Compare it with your weight after two or three weeks and adjust."))
                .vpText(.small, color: VPColor.inkMuted)
                .padding(.horizontal, VPSpacing.xxs)
            Button(hasChanges ? String(localized: "Save plan") : String(localized: "Plan saved")) {
                try? context.savePlan(draft)
                edited = nil
            }
            .buttonStyle(.vpPrimary)
            .disabled(!hasChanges)
        }
    }

    private func goalCard(_ draft: PlanDraft, facts: PersonFacts, expenditure: Double, floor: Double) -> some View {
        let outcome = draft.outcome(currentWeight: facts.weightKg, expenditure: expenditure, floor: floor)
        let title = draft.kind == .maintain
            ? String(localized: "Maintain, at \(DisplayFormat.number(facts.weightKg, decimals: 1)) kg")
            : String(localized: "\(draft.kind.title), to \(DisplayFormat.number(draft.goalWeight, decimals: 1)) kg")
        let detail: String
        if draft.kind == .maintain {
            detail = String(localized: "Eat what you burn")
        } else if outcome.weeks > 0, let date = Calendar.current.date(byAdding: .weekOfYear, value: outcome.weeks, to: .now) {
            detail = String(localized: "\(DisplayFormat.pace(draft.pace)) kg a week, reached around \(date.formatted(.dateTime.day().month(.wide)))")
        } else {
            detail = String(localized: "\(DisplayFormat.pace(draft.pace)) kg a week")
        }
        return link(title, detail) { route = .goal }
    }

    private func link(_ title: String, _ detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VPCard {
                HStack(spacing: VPSpacing.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).vpText(.bodyStrong)
                        Text(detail).vpText(.small, color: VPColor.inkMuted)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: VPSpacing.xs)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(VPColor.inkMuted)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func maximumCard(
        _ draft: PlanDraft, burn: Expenditure, floor: Double, set: @escaping (Double) -> Void
    ) -> some View {
        let expenditure = burn.kcal
        let average = PlanRule.weeklyAverage(draft.settings)
        let difference = average.rounded() - expenditure.rounded()
        let change = PlanRule.weeklyWeightChange(draft.settings, expenditure: expenditure)
        let effect: String
        if abs(difference) < 1 {
            effect = String(localized: "That is what you burn, so your weight stays about the same.")
        } else if difference > 0 {
            effect = String(localized: "That is \(DisplayFormat.whole(difference)) kcal more than you burn, about \(DisplayFormat.pace(change)) kg up a week.")
        } else {
            effect = String(localized: "That is \(DisplayFormat.whole(-difference)) kcal less than you burn, about \(DisplayFormat.pace(-change)) kg down a week.")
        }
        return VPCard {
            VStack(spacing: VPSpacing.m) {
                Text(String(localized: "Maximum on rest days")).vpText(.label, color: VPColor.inkMuted)
                VPNumberInput(
                    label: String(localized: "Maximum on rest days"),
                    value: Binding(get: { draft.settings.restDayMaximum }, set: set),
                    range: floor...6000, step: 50, unit: "kcal"
                )
                VPLine()
                VStack(alignment: .leading, spacing: VPSpacing.xs) {
                    row(String(localized: "Your plan, average per day"), vpKcal(average))
                    row(String(localized: "You burn, average per day"), vpKcal(expenditure))
                    Text(String(localized: "What you burn is \(burn.sourceText).")).vpText(.small, color: VPColor.inkMuted)
                    Text(effect).vpText(.small, color: VPColor.inkMuted)
                    if draft.settings.restDayMaximum <= floor {
                        Text(String(localized: "The plan does not go below the \(DisplayFormat.whole(floor)) kcal your body uses at rest."))
                            .vpText(.small, color: VPColor.inkMuted)
                    }
                }
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).vpText(.small, color: VPColor.inkMuted)
            Spacer(minLength: VPSpacing.xs)
            Text(value).vpText(.bodyStrong)
        }
    }

    private func trainingCard(_ draft: PlanDraft, change: @escaping ((inout PlanDraft) -> Void) -> Void) -> some View {
        VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.m) {
                Text(String(localized: "Training days")).vpText(.cardTitle)
                HStack(spacing: VPSpacing.xxs) {
                    ForEach(Weekday.allCases, id: \.self) { day in
                        let isOn = draft.settings.trainingDays.contains(day)
                        Button {
                            change { $0.settings.trainingDays.formSymmetricDifference([day]) }
                        } label: {
                            Text(day.shortName)
                                .vpText(.bodyStrong, color: isOn ? VPColor.onHoney : VPColor.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, minHeight: VPSize.touchMin)
                                .background(
                                    isOn ? VPColor.honey : VPColor.surfaceRaised,
                                    in: RoundedRectangle(cornerRadius: VPRadius.button, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(day.fullName)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                Text(String(localized: "Extra on those days")).vpText(.bodyStrong)
                VStack(spacing: VPSpacing.xs) {
                    VPNumberInput(
                        label: String(localized: "Extra on training days"),
                        value: Binding(get: { draft.settings.trainingExtra }, set: { value in change { $0.settings.trainingExtra = value } }),
                        range: 0...1000, step: 50, unit: "kcal", size: .medium
                    )
                    Text(String(localized: "makes \(vpKcal(PlanRule.trainingDayMaximum(draft.settings)))"))
                        .vpText(.small, color: VPColor.inkMuted)
                }
                .frame(maxWidth: .infinity)
                Text(draft.settings.trainingDays.isEmpty
                    ? String(localized: "Pick the days you usually train. The chosen days count, not whether you trained.")
                    : String(localized: "The extra goes to carbs, your fuel for training."))
                    .vpText(.small, color: VPColor.inkMuted)
            }
        }
    }

    private func macrosCard(_ draft: PlanDraft, weight: Double, change: @escaping ((inout PlanDraft) -> Void) -> Void) -> some View {
        let trains = !draft.settings.trainingDays.isEmpty
        let maximum = trains ? PlanRule.trainingDayMaximum(draft.settings) : draft.settings.restDayMaximum
        let targets = PlanRule.macros(draft.settings, dayMaximum: maximum)
        let restCarbs = PlanRule.macros(draft.settings, dayMaximum: draft.settings.restDayMaximum).carbs
        let energy: [(VPMacro, Double)] = [
            (.protein, targets.protein * PlanRule.kcalPerGramProtein),
            (.carbs, targets.carbs * PlanRule.kcalPerGramCarbs),
            (.fat, targets.fat * PlanRule.kcalPerGramFat),
        ]
        let total = max(energy.map(\.1).reduce(0, +), 1)
        func share(_ macro: VPMacro) -> String {
            let part = energy.first { $0.0 == macro }?.1 ?? 0
            return (part / total).formatted(.percent.precision(.fractionLength(0)))
        }
        func perKg(_ grams: Double) -> String {
            String(localized: "\(DisplayFormat.number(weight > 0 ? grams / weight : 0, decimals: 1)) g per kg")
        }
        return VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.m) {
                HStack(alignment: .firstTextBaseline) {
                    Text(String(localized: "Macros")).vpText(.cardTitle)
                    Spacer()
                    Text(trains ? String(localized: "on a training day") : String(localized: "every day"))
                        .vpText(.small, color: VPColor.inkMuted)
                }
                GeometryReader { geometry in
                    HStack(spacing: VPSpacing.xxs) {
                        ForEach(energy, id: \.0) { macro, kcal in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(VPColor.honeyData.opacity(macro.opacity))
                                .frame(width: max(0, (geometry.size.width - 2 * VPSpacing.xxs) * kcal / total))
                        }
                    }
                }
                .frame(height: 12)
                .accessibilityElement()
                .accessibilityLabel(String(localized: "Share of energy"))
                .accessibilityValue(String(localized: "Protein \(share(.protein)), carbs \(share(.carbs)), fat \(share(.fat))"))
                VPLine()
                macroRow(.protein, share(.protein), perKg(targets.protein)) {
                    VPNumberInput(
                        label: VPMacro.protein.title,
                        value: Binding(get: { draft.settings.proteinGrams }, set: { value in change { $0.settings.proteinGrams = value } }),
                        range: 0...400, step: 5, unit: "g", size: .compact, spreads: false
                    )
                }
                VPLine()
                macroRow(.carbs, share(.carbs), trains ? String(localized: "\(DisplayFormat.whole(restCarbs)) g on rest days") : String(localized: "What is left after protein and fat")) {
                    Text("\(DisplayFormat.whole(targets.carbs)) g").vpText(.metric).padding(.trailing, VPSpacing.xl)
                }
                VPLine()
                macroRow(.fat, share(.fat), perKg(targets.fat)) {
                    VPNumberInput(
                        label: VPMacro.fat.title,
                        value: Binding(get: { draft.settings.fatGrams }, set: { value in change { $0.settings.fatGrams = value } }),
                        range: 0...250, step: 5, unit: "g", size: .compact, spreads: false
                    )
                }
                if targets.carbs <= 0 {
                    Text(String(localized: "Protein and fat already fill the day, so no carbs are left. Lower one of them or raise the maximum."))
                        .vpText(.small, color: VPColor.inkMuted)
                }
            }
        }
    }

    private func macroRow<Trailing: View>(
        _ macro: VPMacro, _ share: String, _ detail: String, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: VPSpacing.xs) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: VPSpacing.xs) {
                    Circle().fill(VPColor.honeyData.opacity(macro.opacity)).frame(width: 10, height: 10).accessibilityHidden(true)
                    // With large text the share moves under the name, so the row still fits the screen.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: VPSpacing.xs) {
                            Text(macro.title).vpText(.bodyStrong)
                            Text(share).vpText(.small, color: VPColor.inkMuted)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(macro.title).vpText(.bodyStrong).lineLimit(1).minimumScaleFactor(0.6)
                            Text(share).vpText(.small, color: VPColor.inkMuted)
                        }
                    }
                }
                Text(detail).vpText(.small, color: VPColor.inkMuted)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: VPSpacing.xxs)
            trailing()
        }
    }
}

extension Weekday {
    private var date: Date {
        // 1 January 2024 was a Monday.
        Calendar(identifier: .gregorian).date(from: DateComponents(year: 2024, month: 1, day: rawValue)) ?? .now
    }

    /// "Mo", "Tu": two letters, as on the plan.
    var shortName: String { String(date.formatted(.dateTime.weekday(.abbreviated)).prefix(2)) }
    var fullName: String { date.formatted(.dateTime.weekday(.wide)) }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
