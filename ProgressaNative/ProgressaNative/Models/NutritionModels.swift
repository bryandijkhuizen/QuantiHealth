import Foundation

enum SupplementUnitKind: String, Codable { case mass, count }

struct Supplement: Identifiable, Codable, Equatable {
    let id: String
    let userId: String
    var name: String
    var unitKind: SupplementUnitKind
    var countUnit: String
    var perCountGrams: Double?
    var massInputUnit: String
    var createdAt: Date
}

struct SupplementIntake: Identifiable, Codable, Equatable {
    let id: String
    let supplementId: String
    var amountGrams: Double
    var takenAt: Date
}

enum SupplementReminderFrequency: String, CaseIterable, Codable, Identifiable {
    case daily, weekly, custom
    var id: String { rawValue }
}

struct SupplementPreferences: Codable, Equatable {
    let supplementId: String
    var keepStreak: Bool
    var reminderEnabled: Bool
    var frequency: SupplementReminderFrequency
    var hour: Int
    var minute: Int
    var weekday: Int
    var weekdaysMask: Int
    static func defaults(for id: String) -> SupplementPreferences {
        SupplementPreferences(supplementId: id, keepStreak: false, reminderEnabled: false, frequency: .daily, hour: 9, minute: 0, weekday: 1, weekdaysMask: 0)
    }
}

struct SupplementSnapshot: Codable, Equatable {
    var supplements: [Supplement]
    var intakes: [String: [SupplementIntake]]
    var preferences: [String: SupplementPreferences]
    var savedAt: Date
}
