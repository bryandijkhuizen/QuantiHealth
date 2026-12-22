import Foundation

/// What Apple Health knows that Vitaplate uses. Every part is `nil` or empty when Health has nothing,
/// which also happens when reading was not allowed: Health does not tell the two apart.
struct HealthSnapshot: Equatable, Sendable {
    var weightKg: Double?
    var weightDate: Date?
    var heightCm: Double?
    var birthYear: Int?
    var sex: BiologicalSex?
    var energyDays: [EnergyDay] = []
}

/// One logged entry as Apple Health gets it.
struct HealthEntry: Equatable, Sendable, Identifiable {
    let id: UUID
    /// Start of the day the entry belongs to.
    let day: Date
    let loggedAt: Date
    let name: String
    let nutrients: Nutrients

    /// Changes when anything that Health stores changes, so a changed entry is written again.
    var mark: String {
        func text(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "-" }
        return [
            name, String(Int(day.timeIntervalSince1970)),
            text(nutrients.kcal), text(nutrients.protein), text(nutrients.carbs), text(nutrients.fat),
            text(nutrients.saturatedFat), text(nutrients.fibre), text(nutrients.salt),
        ].joined(separator: "|")
    }

    /// The moment Health shows: when it was logged, or noon when it was logged for another day.
    func date(calendar: Calendar = .current) -> Date {
        if calendar.isDate(loggedAt, inSameDayAs: day) { return loggedAt }
        return calendar.date(byAdding: .hour, value: 12, to: day) ?? day
    }
}

enum HealthSyncRule {
    /// Health stores sodium, labels show salt. Salt is 2.5 times its sodium.
    static func sodiumGrams(saltGrams: Double) -> Double { saltGrams / 2.5 }

    struct Saved: Equatable, Sendable {
        var id: UUID
        var mark: String
    }

    struct Plan: Equatable, Sendable {
        /// Entries to write, because Health does not have them or has an older version.
        var write: [UUID]
        /// Entries to take out of Health first: deleted here, changed, or saved twice.
        var remove: [UUID]
    }

    /// Makes Health match the entries of one day, without saving anything twice.
    static func plan(entries: [HealthEntry], saved: [Saved]) -> Plan {
        let current = Dictionary(entries.map { ($0.id, $0.mark) }, uniquingKeysWith: { first, _ in first })
        var counts: [UUID: Int] = [:]
        for item in saved { counts[item.id, default: 0] += 1 }
        var remove: [UUID] = []
        var upToDate: Set<UUID> = []
        for item in saved where !remove.contains(item.id) && !upToDate.contains(item.id) {
            if current[item.id] == item.mark, counts[item.id] == 1 {
                upToDate.insert(item.id)
            } else {
                remove.append(item.id)
            }
        }
        return Plan(write: entries.map(\.id).filter { !upToDate.contains($0) }, remove: remove)
    }

    /// The days on which something was added, changed, moved or deleted.
    static func changedDays(before: [HealthEntry], after: [HealthEntry]) -> Set<Date> {
        let old = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let new = Dictionary(after.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var days: Set<Date> = []
        for (id, entry) in new where old[id]?.mark != entry.mark {
            days.insert(entry.day)
            if let was = old[id] { days.insert(was.day) }
        }
        for (id, entry) in old where new[id] == nil { days.insert(entry.day) }
        return days
    }
}

extension ExpenditureRule {
    /// Measured when Apple Health has enough full days, otherwise the estimate.
    static func best(days: [EnergyDay], today: Date, fallback: Expenditure, calendar: Calendar = .current) -> Expenditure {
        measuredAverage(days, today: today, calendar: calendar) ?? fallback
    }

    /// Average burn over the full days from `start` through `end`. `nil` with fewer than three measured days.
    static func average(_ days: [EnergyDay], from start: Date, through end: Date, minimumDays: Int = 3) -> Double? {
        let totals = days.filter { $0.date >= start && $0.date <= end }.compactMap(\.total)
        guard totals.count >= minimumDays else { return nil }
        return totals.reduce(0, +) / Double(totals.count)
    }
}
