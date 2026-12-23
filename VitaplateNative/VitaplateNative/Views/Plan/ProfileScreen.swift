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
            if comesFromVita {
                Text(String(localized: "Some of this comes from another Vita app. Change it here and the other apps follow."))
                    .vpText(.small, color: VPColor.inkMuted)
                    .padding(.horizontal, VPSpacing.xxs)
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
            // A first time: start from what Apple Health knows.
            let snapshot = health?.snapshot
            weight = snapshot?.weightKg.map { ($0 * 10).rounded() / 10 }
            height = snapshot?.heightCm?.rounded()
            age = snapshot?.birthYear.map { Double(year - $0) }
            sex = snapshot?.sex
            // What another Vita app knows goes before Apple Health: the person typed it.
            func shared(_ field: SharedField) -> String? { account?.shared?.fields[field.rawValue]?.value }
            if let value = shared(.weightKg).flatMap(Double.init) { weight = (value * 10).rounded() / 10 }
            if let value = shared(.heightCm).flatMap(Double.init) { height = value.rounded() }
            if let value = shared(.birthYear).flatMap(Double.init) { age = Double(year) - value }
            if let value = shared(.sex).flatMap(BiologicalSex.init(rawValue:)) { sex = value }
            return
        }
        weight = known.weightKg
        height = known.heightCm
        age = known.age(in: year)
        sex = known.sex
        activity = known.activity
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
