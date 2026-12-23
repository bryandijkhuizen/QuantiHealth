import Foundation

/// A plan as the server keeps it: the same numbers as `PlanSettings`, with ISO weekdays.
struct RemotePlan: Codable, Equatable, Sendable {
    var restDayMaximum: Double
    var trainingExtra: Double
    var trainingWeekdays: [Int]
    var proteinGrams: Double
    var fatGrams: Double

    init(_ settings: PlanSettings) {
        restDayMaximum = settings.restDayMaximum
        trainingExtra = settings.trainingExtra
        trainingWeekdays = settings.trainingDays.map(\.rawValue).sorted()
        proteinGrams = settings.proteinGrams
        fatGrams = settings.fatGrams
    }

    var settings: PlanSettings {
        PlanSettings(
            restDayMaximum: restDayMaximum, trainingExtra: trainingExtra,
            trainingDays: Set(trainingWeekdays.compactMap(Weekday.init(rawValue:))),
            proteinGrams: proteinGrams, fatGrams: fatGrams
        )
    }
}

/// A plan an assistant proposed. It changes nothing until the person accepts it here.
struct PlanProposal: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var plan: RemotePlan
    var reason: String
}

/// One logged item as it goes to the server.
struct SyncEntry: Codable, Equatable, Sendable {
    var id: String
    var meal: String
    var name: String
    var amount: Double
    var unit: String
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var saturatedFat: Double?
    var fibre: Double?
    var salt: Double?
    var loggedAt: Date
}

struct SyncDay: Codable, Equatable, Sendable {
    var date: String
    var entries: [SyncEntry]
}

/// What goes to the server and when. The iPhone is the source: a day is sent again whenever
/// it differs from what was sent last, and a day that became empty is cleared there.
enum SyncRule {
    /// The day as the server names it, in the person's own calendar: "2026-12-23".
    static func dayKey(_ day: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Changes when anything about the day's entries changes. Stable between launches.
    static func fingerprint(_ entries: [SyncEntry]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ text: String) {
            for byte in text.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01b3
            }
        }
        for entry in entries.sorted(by: { $0.id < $1.id }) {
            mix(entry.id); mix(entry.meal); mix(entry.name); mix(entry.unit)
            for value in [entry.amount, entry.kcal, entry.protein, entry.carbs, entry.fat,
                          entry.saturatedFat ?? -1, entry.fibre ?? -1, entry.salt ?? -1] {
                mix(String(value)); mix("|")
            }
        }
        return "\(entries.count)-\(String(hash, radix: 16))"
    }

    /// The days to send: changed or new ones with their entries, and days that are gone as empty.
    /// - Parameter sent: per day, the fingerprint of what the server has.
    static func daysToSend(_ days: [String: [SyncEntry]], sent: [String: String], limit: Int = 60) -> [SyncDay] {
        let changed = days.filter { sent[$0.key] != fingerprint($0.value) }
            .map { SyncDay(date: $0.key, entries: $0.value.sorted { $0.loggedAt < $1.loggedAt }) }
        let gone = sent.keys.filter { days[$0] == nil }.map { SyncDay(date: $0, entries: []) }
        // Newest first, so today reaches the server before an old backlog does.
        return Array((changed + gone).sorted { $0.date > $1.date }.prefix(limit))
    }

    /// What the server has after `days` were sent.
    static func afterSending(_ days: [SyncDay], sent: [String: String]) -> [String: String] {
        var next = sent
        for day in days {
            if day.entries.isEmpty { next[day.date] = nil } else { next[day.date] = fingerprint(day.entries) }
        }
        return next
    }

    /// A proposal can be accepted while it stays at or above what the body uses at rest.
    static func canAccept(_ proposal: PlanProposal, floor: Double) -> Bool {
        proposal.plan.restDayMaximum >= floor
    }

    /// The plan after accepting a proposal. The goal stays; the maximum is now a chosen number.
    static func accepting(_ proposal: PlanProposal, into draft: PlanDraft) -> PlanDraft {
        var next = draft
        next.settings = proposal.plan.settings
        next.maximumSetByHand = true
        return next
    }
}
