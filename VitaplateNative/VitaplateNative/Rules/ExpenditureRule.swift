import Foundation

/// One day of energy from Apple Health. A part is `nil` when Health has nothing for it.
struct EnergyDay: Equatable, Sendable {
    var date: Date
    var active: Double?
    var resting: Double?

    /// A day counts only when both parts were measured.
    var total: Double? {
        guard let active, let resting, active > 0, resting > 0 else { return nil }
        return active + resting
    }
}

enum BiologicalSex: String, Codable, Sendable { case female, male }

enum ActivityLevel: String, CaseIterable, Codable, Sendable {
    case sedentary, light, moderate, high

    var factor: Double {
        switch self {
        case .sedentary: 1.2
        case .light: 1.375
        case .moderate: 1.55
        case .high: 1.725
        }
    }
}

enum Expenditure: Equatable, Sendable {
    /// Average of complete days from Apple Health.
    case measured(kcal: Double, days: Int)
    /// Mifflin-St Jeor times an activity level. Say that it is an estimate.
    case estimated(kcal: Double)

    var kcal: Double {
        switch self {
        case let .measured(kcal, _), let .estimated(kcal): kcal
        }
    }
}

enum ExpenditureRule {
    static let windowDays = 28
    static let minimumUsableDays = 7

    /// Average active plus resting energy over the last 28 days before `today`, complete days only.
    /// Today is left out because it is not finished. `nil` with fewer than 7 usable days.
    static func measuredAverage(_ days: [EnergyDay], today: Date, calendar: Calendar = .current) -> Expenditure? {
        let end = calendar.startOfDay(for: today)
        guard let start = calendar.date(byAdding: .day, value: -windowDays, to: end) else { return nil }
        let totals = days
            .filter { $0.date >= start && $0.date < end }
            .compactMap(\.total)
        guard totals.count >= minimumUsableDays else { return nil }
        return .measured(kcal: totals.reduce(0, +) / Double(totals.count), days: totals.count)
    }

    /// Resting energy per day, Mifflin-St Jeor.
    static func mifflinStJeor(weightKg: Double, heightCm: Double, ageYears: Double, sex: BiologicalSex) -> Double {
        10 * weightKg + 6.25 * heightCm - 5 * ageYears + (sex == .male ? 5 : -161)
    }

    static func estimate(
        weightKg: Double, heightCm: Double, ageYears: Double, sex: BiologicalSex, activity: ActivityLevel
    ) -> Expenditure {
        .estimated(kcal: mifflinStJeor(weightKg: weightKg, heightCm: heightCm, ageYears: ageYears, sex: sex) * activity.factor)
    }
}
