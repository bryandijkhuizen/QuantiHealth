import Foundation
import SwiftData

/// The seven moments of the day, in the order of the day.
enum MealKind: String, CaseIterable, Codable, Sendable {
    case breakfast, afterBreakfast, lunch, afterLunch, dinner, afterDinner, snacks

    var position: Int { MealKind.allCases.firstIndex(of: self) ?? 0 }

    /// Breakfast, lunch and dinner are on for a new user.
    var isOnByDefault: Bool {
        switch self {
        case .breakfast, .lunch, .dinner: true
        default: false
        }
    }

    var title: String {
        switch self {
        case .breakfast: String(localized: "Breakfast")
        case .afterBreakfast: String(localized: "After breakfast")
        case .lunch: String(localized: "Lunch")
        case .afterLunch: String(localized: "After lunch")
        case .dinner: String(localized: "Dinner")
        case .afterDinner: String(localized: "After dinner")
        case .snacks: String(localized: "Snacks")
        }
    }
}

@Model
final class MealSlot {
    @Attribute(.unique) var kindRaw: String
    var isEnabled: Bool

    init(kind: MealKind, isEnabled: Bool) {
        self.kindRaw = kind.rawValue
        self.isEnabled = isEnabled
    }

    var kind: MealKind { MealKind(rawValue: kindRaw) ?? .snacks }

    /// Makes sure all seven slots exist. Safe to call on every launch.
    @MainActor
    static func seedIfNeeded(in context: ModelContext) throws {
        let existing = Set(try context.fetch(FetchDescriptor<MealSlot>()).map(\.kindRaw))
        for kind in MealKind.allCases where !existing.contains(kind.rawValue) {
            context.insert(MealSlot(kind: kind, isEnabled: kind.isOnByDefault))
        }
        if context.hasChanges { try context.save() }
    }
}
