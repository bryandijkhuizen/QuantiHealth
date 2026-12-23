import Foundation

/// The values of one day row sent to the server. The raw value is the JSON key.
enum DayRowField: String, CaseIterable {
    // Totals of the local day.
    case steps, activeEnergyKcal, basalEnergyKcal, dietaryEnergyKcal, dietaryWaterMl
    case dietaryCarbohydratesG, dietaryProteinG, dietaryFatG
    // Average of that day's measurements.
    case hrvMs, restingHeartBpm, respiratoryRate, oxygenSaturation, bodyTemperatureC, wristTemperatureC
    // Last measurement of the day.
    case bodyMassKg, vo2Max
    // Main sleep of the night that ends on this day.
    case sleepMinutes, sleepREMMinutes, sleepCoreMinutes, sleepDeepMinutes, sleepAwakeMinutes, sleepInBedMinutes
    case recoveryScore, sleepScore

    static let totals: [DayRowField] = [.steps, .activeEnergyKcal, .basalEnergyKcal, .dietaryEnergyKcal, .dietaryWaterMl, .dietaryCarbohydratesG, .dietaryProteinG, .dietaryFatG]
    static let averages: [DayRowField] = [.hrvMs, .restingHeartBpm, .respiratoryRate, .oxygenSaturation, .bodyTemperatureC, .wristTemperatureC]
    static let latest: [DayRowField] = [.bodyMassKg, .vo2Max]
    static let sleep: [DayRowField] = [.sleepMinutes, .sleepREMMinutes, .sleepCoreMinutes, .sleepDeepMinutes, .sleepAwakeMinutes, .sleepInBedMinutes]
    static let scores: [DayRowField] = [.recoveryScore, .sleepScore]
}

/// One measurement and the instant that decides which day it belongs to.
struct DatedValue: Equatable {
    let date: Date
    let value: Double
}

/// What was read from Apple Health for the upload window, before it is grouped into days.
struct DayRowInput: Equatable {
    /// Day totals from statistics queries, keyed by any instant inside the local day.
    var totals: [DayRowField: [Date: Double]] = [:]
    /// Single measurements for the averaged and last-of-day fields.
    var samples: [DayRowField: [DatedValue]] = [:]
    var sleep: [SleepInterval] = []
}

/// One local calendar day with only the values that were measured.
struct HealthDay: Equatable {
    /// Start of the local day.
    let date: Date
    var values: [DayRowField: Double] = [:]
    var bedtime: Date?
    var wake: Date?
    var vo2MaxMeasuredAt: Date?
}

/// Builds the day rows for the server: one complete row per local calendar day, computed
/// from Apple Health on every sync. A value that was not measured is never sent as 0.
enum DailyHealthRows {
    static let defaultWindowDays = 30

    /// yyyy-MM-dd of the local calendar day, in the calendar's time zone.
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// How many days a normal sync covers: 30, or more when the last successful upload is
    /// further back, so a month without opening the app leaves no gap.
    static func windowDays(lastSync: Date?, now: Date, calendar: Calendar = .current) -> Int {
        guard let lastSync, lastSync < now else { return defaultWindowDays }
        let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: lastSync), to: calendar.startOfDay(for: now)).day ?? 0
        return max(defaultWindowDays, gap + 2)
    }

    /// Groups the readings into local days. Only days with at least one value are returned.
    static func days(from input: DayRowInput, calendar: Calendar = .current) -> [HealthDay] {
        var days: [Date: HealthDay] = [:]
        func set(_ field: DayRowField, _ value: Double, on day: Date) {
            guard value.isFinite else { return }
            days[day, default: HealthDay(date: day)].values[field] = value
        }
        for field in DayRowField.totals {
            var sums: [Date: Double] = [:]
            for (date, value) in input.totals[field] ?? [:] where value.isFinite && value > 0 {
                sums[calendar.startOfDay(for: date), default: 0] += value
            }
            for (day, value) in sums { set(field, value, on: day) }
        }
        for field in DayRowField.averages {
            let valid = (input.samples[field] ?? []).filter { $0.value.isFinite && $0.value > 0 }
            for (day, samples) in Dictionary(grouping: valid, by: { calendar.startOfDay(for: $0.date) }) {
                set(field, samples.map(\.value).reduce(0, +) / Double(samples.count), on: day)
            }
        }
        for field in DayRowField.latest {
            let valid = (input.samples[field] ?? []).filter { $0.value.isFinite && $0.value > 0 }
            for (day, samples) in Dictionary(grouping: valid, by: { calendar.startOfDay(for: $0.date) }) {
                guard let last = samples.max(by: { $0.date < $1.date }) else { continue }
                set(field, last.value, on: day)
                if field == .vo2Max { days[day]?.vo2MaxMeasuredAt = last.date }
            }
        }
        for night in SleepMath.nights(from: input.sleep, calendar: calendar) {
            let day = calendar.startOfDay(for: night.date)
            set(.sleepMinutes, night.asleepMinutes, on: day)
            if night.hasStages {
                set(.sleepREMMinutes, night.remMinutes, on: day)
                set(.sleepCoreMinutes, night.coreMinutes, on: day)
                set(.sleepDeepMinutes, night.deepMinutes, on: day)
                set(.sleepAwakeMinutes, night.awakeMinutes, on: day)
            }
            if night.inBedMinutes > 0 { set(.sleepInBedMinutes, night.inBedMinutes, on: day) }
            days[day]?.bedtime = night.bedtime
            days[day]?.wake = night.wake
        }
        return days.values.sorted { $0.date < $1.date }
    }

    /// The history the scores are calculated against, made from the same day values that
    /// are uploaded.
    static func baselineHistory(_ days: [HealthDay]) -> BaselineHistory {
        func series(_ field: DayRowField) -> [BiomarkerSample] {
            days.compactMap { day in day.values[field].map { BiomarkerSample(date: day.date, value: $0) } }
        }
        return BaselineHistory(
            hrv: series(.hrvMs), restingHeartRate: series(.restingHeartBpm),
            respiratoryRate: series(.respiratoryRate), oxygenSaturation: series(.oxygenSaturation),
            wristTemperature: series(.wristTemperatureC), sleepMinutes: series(.sleepMinutes),
            sleepDetail: days.compactMap { day in
                day.values[.sleepMinutes] == nil ? nil : SleepDayDetail(
                    date: day.date, remMinutes: day.values[.sleepREMMinutes] ?? 0,
                    deepMinutes: day.values[.sleepDeepMinutes] ?? 0,
                    awakeMinutes: day.values[.sleepAwakeMinutes] ?? 0,
                    inBedMinutes: day.values[.sleepInBedMinutes] ?? 0
                )
            }
        )
    }

    /// Adds the recovery and sleep score to every day, with the calculation the app's own
    /// score history uses (`ScoreHistory`), so app and server agree on a day.
    static func scored(_ days: [HealthDay], calendar: Calendar = .current) -> [HealthDay] {
        let history = baselineHistory(days)
        return days.map { day in
            var summary = HealthSummary()
            summary.hrvMs = day.values[.hrvMs] ?? 0
            summary.restingHeartBpm = day.values[.restingHeartBpm] ?? 0
            summary.respiratoryRate = day.values[.respiratoryRate] ?? 0
            summary.wristTemperatureC = day.values[.wristTemperatureC] ?? 0
            summary.sleepMinutes = day.values[.sleepMinutes] ?? 0
            summary.sleepREMMinutes = day.values[.sleepREMMinutes] ?? 0
            summary.sleepDeepMinutes = day.values[.sleepDeepMinutes] ?? 0
            summary.sleepAwakeMinutes = day.values[.sleepAwakeMinutes] ?? 0
            summary.sleepInBedMinutes = day.values[.sleepInBedMinutes] ?? 0
            // Workouts only move strain, which is not uploaded; recovery does not use them.
            let result = ScoreHistory.score(summary, workouts: [], history: history, day: day.date, calendar: calendar)
            var scored = day
            if let recovery = result.recovery { scored.values[.recoveryScore] = Double(recovery) }
            if let sleep = result.sleep { scored.values[.sleepScore] = Double(sleep) }
            return scored
        }
    }

    /// The rows to upload for `from` (nil = everything that was read) through `now`'s day.
    ///
    /// - A field with no value anywhere in what was read is left out of every row: Apple
    ///   Health may not allow reading it, so the server keeps what it has.
    /// - Any other field without a value on a day is `null`, which clears the server value.
    /// - Days between the first day and today are all sent, also when empty (today itself
    ///   only once it has a value). Nothing is returned when nothing at all was read
    ///   (locked phone, no permission).
    static func rows(from input: DayRowInput, from start: Date?, now: Date, calendar: Calendar = .current) -> [[String: Any]] {
        let today = calendar.startOfDay(for: now)
        let all = scored(days(from: input, calendar: calendar).filter { $0.date <= today }, calendar: calendar)
        guard let earliest = all.first?.date else { return [] }
        var available = Set(all.flatMap { $0.values.keys })
        if available.contains(.sleepMinutes) { available.formUnion(DayRowField.sleep) }
        available.formUnion(DayRowField.scores)
        let byDay = Dictionary(all.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
        let computedAt = now.ISO8601Format()
        var rows: [[String: Any]] = []
        var day = max(start.map { calendar.startOfDay(for: $0) } ?? earliest, earliest)
        while day <= today {
            let measured = byDay[day] ?? HealthDay(date: day)
            var row: [String: Any] = [
                "date": dayKey(day, calendar: calendar), "timeZone": calendar.timeZone.identifier,
                "computedAt": computedAt, "scoreVersion": ScoreHistory.scoreVersion,
            ]
            for field in DayRowField.allCases where available.contains(field) {
                row[field.rawValue] = measured.values[field].map { rounded($0, field) as Any } ?? NSNull()
            }
            if available.contains(.sleepMinutes) {
                row["sleepStart"] = measured.bedtime.map { $0.ISO8601Format() as Any } ?? NSNull()
                row["sleepEnd"] = measured.wake.map { $0.ISO8601Format() as Any } ?? NSNull()
            }
            if available.contains(.vo2Max) {
                row["vo2MaxMeasuredAt"] = measured.vo2MaxMeasuredAt.map { $0.ISO8601Format() as Any } ?? NSNull()
                row["vo2MaxSource"] = measured.vo2MaxMeasuredAt == nil ? NSNull() : "healthkit" as Any
            }
            rows.append(row)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        // Today without any measurement yet (just after midnight) is not sent: there is
        // nothing to replace, and an empty row would become the server's newest day.
        if byDay[today] == nil, rows.last?["date"] as? String == dayKey(today, calendar: calendar) { rows.removeLast() }
        return rows
    }

    private static func rounded(_ value: Double, _ field: DayRowField) -> Double {
        switch field {
        case .steps, .recoveryScore, .sleepScore: return value.rounded()
        default: return (value * 100).rounded() / 100
        }
    }
}
