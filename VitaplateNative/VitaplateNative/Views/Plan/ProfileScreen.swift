import SwiftData
import SwiftUI

/// About you: what the estimates are made of. Apple Health can fill this in later.
struct ProfileScreen: View {
    let onDone: () -> Void

    @Query private var profiles: [Profile]
    @Environment(\.modelContext) private var context
    @Environment(VitaplateHealthKitService.self) private var health: VitaplateHealthKitService?
    @Environment(VitaplateAccount.self) private var account: VitaplateAccount?

    @State private var weight: Double?
    @State private var height: Double?
    @State private var age: Double?
    @State private var sex: BiologicalSex?
    @State private var activity = ActivityLevel.light
    @State private var isLoaded = false
    /// What was filled in automatically, to see whether the person changed anything since.
    @State private var filled: Filled?

    private struct Filled: Equatable { var weight: Double?, height: Double?, age: Double?, sex: BiologicalSex? }

    private var year: Int { Calendar.current.component(.year, from: .now) }

    private var measured: Expenditure? {
        ExpenditureRule.measuredAverage(health?.snapshot.energyDays ?? [], today: .now)
    }

    /// True when a fact shown here was set in another Vita app.
    private var comesFromVita: Bool {
        guard account?.isConnected == true else { return false }
        if let profile = profiles.first { return !profile.shareable.sharing.fromVita.isEmpty }
        return account?.shared?.fields.values.contains { $0.value != nil && $0.by != ProfileShareRule.app } == true
    }

    /// True when a fact shown here is the one Quantivita has.
    private var comesFromQuantivita: Bool {
        guard account?.isConnected == true else { return false }
        if let profile = profiles.first {
            let sharing = profile.shareable.sharing
            return !sharing.fromQuantivita.isEmpty || sharing.weightFromQuantivita
        }
        guard let shared = account?.shared else { return false }
        return shared.quantivitaWeightKg != nil || shared.quantivitaHeightCm != nil || shared.quantivitaBirthYear != nil || shared.quantivitaSex != nil
    }

    private var facts: PersonFacts? {
        guard let weight, let height, let age, let sex,
              (30...300).contains(weight), (120...230).contains(height), (16...100).contains(age)
        else { return nil }
        return PersonFacts(weightKg: weight, heightCm: height, birthYear: year - Int(age), sex: sex, activity: activity)
    }

    var body: some View {
        VPDetailScreen(title: String(localized: "About you")) {
            Text(account?.isConnected == true
                ? String(localized: "Vitaplate uses this to estimate what you burn in a day. Weight, height, age and sex are shared with your other Vita apps.")
                : String(localized: "Vitaplate uses this to estimate what you burn in a day. It stays on this iPhone."))
                .vpText(.small, color: VPColor.inkMuted)
                .padding(.horizontal, VPSpacing.xxs)
            if comesFromQuantivita {
                Text(String(localized: "Some of this comes from Quantivita and follows it. What you change here stays as you set it."))
                    .vpText(.small, color: VPColor.inkMuted)
                    .padding(.horizontal, VPSpacing.xxs)
            }
            if comesFromVita {
                Text(String(localized: "Some of this comes from another Vita app. Change it here and the other apps follow."))
                    .vpText(.small, color: VPColor.inkMuted)
                    .padding(.horizontal, VPSpacing.xxs)
            }
            if profiles.isEmpty, account?.isConnected == false {
                Text(String(localized: "Use Quantivita or another Vita app? Connect first and Vitaplate fills this in for you."))
                    .vpText(.small, color: VPColor.inkMuted)
                    .padding(.horizontal, VPSpacing.xxs)
                AccountCard()
            }
            VPCard(padding: 0) {
                VStack(spacing: 0) {
                    VPValueRow(label: String(localized: "Weight"), value: $weight, unit: "kg")
                    VPLine()
                    VPValueRow(label: String(localized: "Height"), value: $height, unit: "cm", decimals: 0)
                    VPLine()
                    VPValueRow(label: String(localized: "Age"), value: $age, unit: String(localized: "yr"), decimals: 0)
                }
                .padding(.horizontal, VPSpacing.m)
            }
            VPCard {
                VStack(alignment: .leading, spacing: VPSpacing.s) {
                    Text(String(localized: "Sex")).vpText(.label, color: VPColor.inkMuted)
                    VPSegment(
                        String(localized: "Sex"),
                        options: [
                            .init(value: BiologicalSex.female, title: String(localized: "Female")),
                            .init(value: BiologicalSex.male, title: String(localized: "Male")),
                        ],
                        selection: $sex
                    )
                    Text(String(localized: "The formula for energy at rest differs between the two."))
                        .vpText(.small, color: VPColor.inkMuted)
                }
            }
            VPSectionLabel(text: String(localized: "How active you are"))
            VPCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(ActivityLevel.allCases.enumerated()), id: \.element) { index, level in
                        if index > 0 { VPLine().padding(.horizontal, VPSpacing.m) }
                        activityRow(level)
                    }
                }
            }
            if let facts {
                Text(measured.map { String(localized: "Apple Health measures about \(DisplayFormat.whole($0.kcal)) kcal a day, so that is used instead of an estimate.") }
                    ?? String(localized: "That comes to about \(DisplayFormat.whole(facts.expenditure(in: year).kcal)) kcal a day. It is an estimate."))
                    .vpText(.small, color: VPColor.inkMuted)
                    .padding(.horizontal, VPSpacing.xxs)
            }
        } bar: {
            Button(String(localized: "Save"), action: save)
                .buttonStyle(.vpPrimary)
                .disabled(facts == nil)
        }
        .onAppear(perform: load)
        .onChange(of: account?.shared) {
            // The shared profile can arrive just after this screen opens. Fill in again while nothing was changed by hand.
            if profiles.isEmpty, filled == Filled(weight: weight, height: height, age: age, sex: sex) { fill() }
        }
    }

    private func activityRow(_ level: ActivityLevel) -> some View {
        Button { activity = level } label: {
            HStack(spacing: VPSpacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(level.title).vpText(.bodyStrong)
                    Text(level.detail).vpText(.small, color: VPColor.inkMuted)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: VPSpacing.xs)
                Image(systemName: activity == level ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(activity == level ? VPColor.honeyData : VPColor.line)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, VPSpacing.m)
            .padding(.vertical, VPSpacing.s)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(activity == level ? .isSelected : [])
    }

    private func load() {
        guard !isLoaded else { return }
        isLoaded = true
        guard let known = profiles.first?.facts else {
            // A first time: start from what is known already.
            fill()
            return
        }
        weight = known.weightKg
        height = known.heightCm
        age = known.age(in: year)
        sex = known.sex
        activity = known.activity
    }

    /// Fills in what Quantivita, another Vita app or Apple Health knows.
    private func fill() {
        let known = ProfileShareRule.prefill(shared: account?.shared, health: health?.snapshot, year: year)
        (weight, height, age, sex) = (known.weightKg, known.heightCm, known.age, known.sex)
        filled = Filled(weight: weight, height: height, age: age, sex: sex)
    }

    private func save() {
        guard let facts else { return }
        if let profile = profiles.first {
            profile.facts = facts
        } else {
            context.insert(Profile(ProfileShareRule.starting(facts, prefilled: account?.shared)))
        }
        try? context.save()
        onDone()
    }
}

extension ActivityLevel {
    var title: String {
        switch self {
        case .sedentary: String(localized: "Mostly sitting")
        case .light: String(localized: "Lightly active")
        case .moderate: String(localized: "Active")
        case .high: String(localized: "Very active")
        }
    }

    var detail: String {
        switch self {
        case .sedentary: String(localized: "Desk work, little exercise")
        case .light: String(localized: "On your feet now and then, training 1 to 3 times a week")
        case .moderate: String(localized: "Moving a lot, training 3 to 5 times a week")
        case .high: String(localized: "Physical work, or training almost every day")
        }
    }
}

extension GoalKind {
    var title: String {
        switch self {
        case .loseWeight: String(localized: "Lose weight")
        case .maintain: String(localized: "Maintain")
        case .buildMuscle: String(localized: "Build muscle")
        }
    }
}
