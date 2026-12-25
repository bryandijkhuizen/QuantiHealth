import Foundation

/// The dashboard as the server sends it (GET /api/users/:id/mac/dashboard).
/// The server has already made one row of every activity, so nothing here can count double.
struct ServerDashboard: Decodable, Equatable {
    var revision: String
    var workouts: [Workout]
    var days: [DayValues]
    var plan: [Planned]
    var zones: [Zone]
    /// Not sent by a server older than 0.24.
    var nutrition: Nutrition?
    var sources: Sources

    struct Workout: Decodable, Equatable {
        var id: String
        var sport: String
        var title: String
        var localDate: String
        var startMinute: Int
        var seconds: Double
        var distanceKm: Double?
        var heartRate: Double?
        var energyKcal: Double?
        var climbMeters: Double?
        var zoneSeconds: [Double]?
        var kmSplits: [Double]?
        var powerWatts: Double?
        var normalizedPowerWatts: Double?
        var cadence: Double?
        var runKind: String?
        var strength: Strength?
        var indoor: Bool?
        var onIce: Bool?
        var bestLapSeconds: Double?
        var lapSeconds: [Double]?
        var swim: Swim?
    }

    struct Nutrition: Decodable, Equatable {
        var plan: Plan?
        var days: [FoodRow]

        struct Plan: Decodable, Equatable {
            var restDayMaximum: Double
            var trainingExtra: Double?
            var trainingWeekdays: [Int]?
            var proteinGrams: Double?
            var fatGrams: Double?
        }

        struct FoodRow: Decodable, Equatable {
            var date: String
            var kcal: Double
            var protein: Double?
            var carbs: Double?
            var fat: Double?
            var waterMl: Double?
        }
    }

    struct Swim: Decodable, Equatable {
        var swolf: Double?
        var poolLengthMeters: Double?
        var strokeRate: Double?
        var openWater: Bool?
    }

    struct Strength: Decodable, Equatable {
        var sets: Int
        var volumeKg: Double?
        var exercises: [Exercise]
    }

    struct Exercise: Decodable, Equatable {
        var name: String
        var muscle: String?
        var secondary: [String]?
        var sets: Int
        var reps: Int?
        var kg: Double?
        var estimatedMax: Double?
    }

    struct DayValues: Decodable, Equatable {
        var date: String
        var steps: Double?
        var activeEnergyKcal: Double?
        var basalEnergyKcal: Double?
        var restingHeartBpm: Double?
        var hrvMs: Double?
        var sleepMinutes: Double?
        var recoveryScore: Double?
    }

    struct Planned: Decodable, Equatable {
        var date: String
        var sport: String
        var title: String
        var seconds: Double?
        var km: Double?
    }

    struct Zone: Decodable, Equatable {
        var zone: Int
        var minBpm: Double?
        var maxBpm: Double?
    }

    struct Sources: Decodable, Equatable {
        var iphone: Source
        var watch: Source
        var strava: Source
        var progressa: Source
        /// Not sent by a server older than 0.24.
        var vitaplate: Source?
        var vitaskate: Source?
    }

    struct Source: Decodable, Equatable {
        var connected: Bool
        var lastReceivedAt: String?
    }

    static func decode(_ data: Data) throws -> ServerDashboard { try JSONDecoder().decode(ServerDashboard.self, from: data) }
}

extension ServerDashboard {
    static func day(_ text: String) -> Day? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? DayMath.day(parts[0], parts[1], parts[2]) : nil
    }

    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        return (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
    }

    /// The moment any source last brought data in.
    var lastData: Date? {
        [sources.iphone, sources.watch, sources.strava, sources.progressa].compactMap { Self.date($0.lastReceivedAt) }.max()
    }

    var lastFromPhone: Date? { Self.date(sources.iphone.lastReceivedAt) }

    /// What the screens show. `newIDs` are workouts that arrived while the app was open.
    func dashboard(now: Date, calendar: Calendar = .current, newIDs: Set<String> = []) -> Dashboard {
        let today = DayMath.day(of: now, calendar: calendar)
        let log = workouts.compactMap { w -> DashWorkout? in
            guard let sport = Sport(rawValue: w.sport), let day = Self.day(w.localDate), w.seconds > 0 else { return nil }
            return DashWorkout(
                id: w.id, sport: sport, day: day, startMinute: w.startMinute, title: w.title, seconds: w.seconds, heartRate: w.heartRate, energyKcal: w.energyKcal,
                distanceKm: w.distanceKm, climbMeters: w.climbMeters, zoneSeconds: w.zoneSeconds?.count == 5 ? w.zoneSeconds : nil,
                runKind: w.runKind.flatMap(RunKind.init), kmSplits: (w.kmSplits?.isEmpty ?? true) ? nil : w.kmSplits,
                indoor: w.indoor, powerWatts: w.powerWatts, normalizedPowerWatts: w.normalizedPowerWatts, cadence: w.cadence,
                onIce: w.onIce, bestLapSeconds: w.bestLapSeconds, lapSeconds: w.lapSeconds,
                openWater: w.swim?.openWater, swolf: w.swim?.swolf, poolLengthMeters: w.swim?.poolLengthMeters, strokeRate: w.swim?.strokeRate,
                sets: w.strength?.sets, volumeKg: w.strength?.volumeKg,
                // An exercise without weight (push-ups) has no estimated 1RM; it stays, so its sets count.
                exercises: w.strength?.exercises.map { e in
                    LiftEntry(name: e.name, muscle: StrengthStats.muscleGroup(stored: e.muscle, name: e.name),
                              secondary: e.secondary ?? StrengthStats.secondaryMuscles(name: e.name, main: StrengthStats.muscleGroup(stored: e.muscle, name: e.name)), sets: e.sets, reps: e.reps ?? 0, kg: e.kg ?? 0, estimatedMax: e.estimatedMax ?? 0)
                },
                isNew: newIDs.contains(w.id))
        }.sorted(by: DashWorkout.newestFirst)

        // Days after the iPhone last sent anything are unknown, not empty.
        let asOf = lastFromPhone.map { min(today, DayMath.day(of: $0, calendar: calendar)) } ?? today
        let data = TrainingData(log: log, today: today, asOf: asOf, trackingStart: log.last?.day ?? today)

        let todayRow = days.first { Self.day($0.date) == today }
        // Last night's resting heart rate, or yesterday's when today has none yet.
        let restingRows: [(Day, Double)] = days.compactMap { row in
            guard let d = Self.day(row.date), let bpm = row.restingHeartBpm, d <= today, d >= today - 1 else { return nil }
            return (d, bpm)
        }
        let resting: Int? = restingRows.max { $0.0 < $1.0 }.map { Int($0.1.rounded()) }
        let foodDays: [FoodDay] = (nutrition?.days ?? []).compactMap { row in
            guard let d = Self.day(row.date) else { return nil }
            return FoodDay(day: d, kcal: row.kcal, protein: row.protein, carbs: row.carbs, fat: row.fat, waterMl: row.waterMl)
        }
        let foodPlan: FoodPlan? = nutrition?.plan.map {
            FoodPlan(restDayMaximum: $0.restDayMaximum, trainingExtra: $0.trainingExtra ?? 0, trainingWeekdays: $0.trainingWeekdays ?? [],
                     proteinGrams: $0.proteinGrams, fatGrams: $0.fatGrams)
        }
        return Dashboard(
            data: data,
            zones: zones.sorted { $0.zone < $1.zone }.map { z in
                let range = switch (z.minBpm, z.maxBpm) {
                case (nil, let max?): "under \(Int(max) + 1)"
                case (let min?, nil): "over \(Int(min) - 1)"
                case (let min?, let max?): "\(Int(min))–\(Int(max))"
                default: ""
                }
                return HeartZone(name: "Z\(z.zone)", range: range)
            },
            plan: planWeeks(),
            today: .init(steps: todayRow?.steps.map { Int($0) }, energyKcal: todayRow?.activeEnergyKcal.map { Int($0) }, heartRate: nil,
                         restingHeartRate: resting),
            health: healthReadings(today: today),
            heartDays: days.compactMap { row in Self.day(row.date).map { HeartDay(day: $0, restingBpm: row.restingHeartBpm, hrvMs: row.hrvMs) } }
                .filter { $0.day <= today && ($0.restingBpm != nil || $0.hrvMs != nil) }.sorted { $0.day < $1.day },
            activityDays: days.compactMap { row -> ActivityDay? in
                guard let d = Self.day(row.date), d <= today, row.steps != nil || row.activeEnergyKcal != nil || row.basalEnergyKcal != nil else { return nil }
                return ActivityDay(day: d, steps: row.steps, activeKcal: row.activeEnergyKcal, restingKcal: row.basalEnergyKcal)
            }.sorted { $0.day < $1.day },
            foodDays: foodDays.sorted { $0.day < $1.day }, foodPlan: foodPlan, foodAvailable: nutrition != nil,
            sources: [
                .init(name: "Apple Watch", connected: true, lastReceived: Self.date(sources.watch.lastReceivedAt), note: "End of the last workout from the Watch"),
                .init(name: "Apple Health", connected: true, lastReceived: lastFromPhone, note: "Steps, sleep, heart and workouts, sent by Quantivita on your iPhone"),
                .init(name: "Strava", connected: sources.strava.connected, lastReceived: Self.date(sources.strava.lastReceivedAt)),
                .init(name: "Progressa", connected: sources.progressa.connected, lastReceived: Self.date(sources.progressa.lastReceivedAt), note: "Last logged session"),
                .init(name: "Vitaplate", connected: sources.vitaplate?.connected ?? false, lastReceived: Self.date(sources.vitaplate?.lastReceivedAt),
                      note: sources.vitaplate == nil ? "Shown after the server is updated" : "Last logged food or plan change"),
                .init(name: "Vitaskate", connected: sources.vitaskate?.connected ?? false, lastReceived: Self.date(sources.vitaskate?.lastReceivedAt),
                      note: sources.vitaskate == nil ? "Shown after the server is updated" : "End of the last skating session"),
            ],
            staleSince: SyncLine.staleSince(lastFromPhone: lastFromPhone, now: now))
    }

    private func planWeeks() -> [PlanWeek] {
        var weeks: [Day: [PlanSession?]] = [:]
        for session in plan {
            guard let day = Self.day(session.date), let sport = Sport(rawValue: session.sport) else { continue }
            let monday = DayMath.weekStart(day)
            var row = weeks[monday] ?? Array(repeating: nil, count: 7)
            // One session per day in the grid: the first planned one.
            if row[day - monday] == nil {
                row[day - monday] = PlanSession(sport: sport, title: session.title, seconds: session.seconds ?? 0, km: session.km)
            }
            weeks[monday] = row
        }
        return weeks.keys.sorted(by: >).map { PlanWeek(monday: $0, phase: "", days: weeks[$0]!) }
    }

    /// Last night's values against what was normal in the days before.
    private func healthReadings(today: Day) -> [Dashboard.HealthReading] {
        let rows = days.compactMap { row in Self.day(row.date).map { ($0, row) } }.filter { $0.0 <= today }.sorted { $0.0 < $1.0 }
        func reading(_ label: String, _ unit: String, _ value: (DayValues) -> Double?, text: (Double) -> String,
                     rangeText: (Double, Double) -> String, heart: Bool = false, estimate: Bool = false) -> Dashboard.HealthReading? {
            let measured = rows.compactMap { day, row in value(row).map { (day, $0) } }
            // Only a value from today or yesterday counts as the latest.
            guard let last = measured.last, last.0 >= today - 1 else { return nil }
            let normal = NormalRange.of(measured.dropLast().map(\.1))
            let all = measured.map(\.1)
            let lo = min(all.min() ?? last.1, normal?.lowerBound ?? last.1), hi = max(all.max() ?? last.1, normal?.upperBound ?? last.1)
            let pad = max((hi - lo) * 0.1, 1)
            var outside: String?
            if let normal {
                if last.1 < normal.lowerBound { outside = "Below normal" } else if last.1 > normal.upperBound { outside = "Above normal" }
            }
            return Dashboard.HealthReading(
                label: label, value: text(last.1), unit: unit, isHeartRate: heart, scale: (lo - pad)...(hi + pad), normal: normal, position: last.1,
                normalText: normal.map { rangeText($0.lowerBound, $0.upperBound) } ?? "after \(NormalRange.minimumDays) days of data",
                estimate: estimate, outside: outside)
        }
        let whole = { (v: Double) in String(Fmt.roundInt(v)) }
        return [
            reading("Recovery", "%", { $0.recoveryScore }, text: whole, rangeText: { "\(whole($0))–\(whole($1))%" }, estimate: true),
            reading("Sleep", "", { $0.sleepMinutes }, text: { Fmt.hm($0 * 60) }, rangeText: { "\(Fmt.hm($0 * 60))–\(Fmt.hm($1 * 60))" }),
            reading("HRV", "ms", { $0.hrvMs }, text: whole, rangeText: { "\(whole($0))–\(whole($1)) ms" }),
            reading("Resting HR", "bpm", { $0.restingHeartBpm }, text: whole, rangeText: { "\(whole($0))–\(whole($1)) bpm" }, heart: true),
        ].compactMap { $0 }
    }
}

/// What is normal for a daily value: the middle 70% of the earlier days.
enum NormalRange {
    static let minimumDays = 14

    static func of(_ values: [Double]) -> ClosedRange<Double>? {
        guard values.count >= minimumDays else { return nil }
        let sorted = values.sorted()
        func at(_ q: Double) -> Double {
            let position = q * Double(sorted.count - 1), i = Int(position)
            return i + 1 < sorted.count ? sorted[i] + (sorted[i + 1] - sorted[i]) * (position - Double(i)) : sorted[i]
        }
        return at(0.15)...at(0.85)
    }
}

/// The line at the bottom of the sidebar.
enum SyncLine {
    enum Tone { case fresh, quiet, warning }
    /// A workout in progress: its values stream in, or the iPhone has gone quiet halfway.
    enum Live: Equatable { case none, streaming, lost(since: Date) }

    /// - Parameters:
    ///   - reachable: the last request to the server succeeded.
    ///   - lastData: when any source last brought data in.
    ///   - lastFromPhone: when the iPhone last sent Apple Health data.
    ///   - lastChecked: when the server last answered, also when nothing was new. The line counts from there,
    ///     so it moves when the user syncs; without it, it counts from the last data.
    static func text(reachable: Bool, lastData: Date?, lastFromPhone: Date?, lastChecked: Date? = nil, live: Live = .none, now: Date, calendar: Calendar = .current) -> (String, Tone) {
        if reachable, live == .streaming { return ("Live", .fresh) }
        if reachable, case .lost(let since) = live { return ("iPhone not reachable · last data \(clock(since, now: now, calendar: calendar))", .warning) }
        guard let lastData else { return (reachable ? "Connected · no data yet" : "Offline · no data yet", reachable ? .quiet : .warning) }
        if !reachable { return ("Offline · last data \(clock(lastData, now: now, calendar: calendar))", .warning) }
        if let phone = lastFromPhone, now.timeIntervalSince(phone) > 24 * 3600 {
            return ("iPhone not reachable · last data \(clock(phone, now: now, calendar: calendar))", .warning)
        }
        if let lastChecked { return ("Synced \(ago(lastChecked, now: now))", .fresh) }
        return ("Updated \(ago(lastData, now: now))", .fresh)
    }

    /// After two days without anything from the iPhone the pages say so, with the moment it last sent data.
    static let staleAfter: TimeInterval = 48 * 3600

    static func staleSince(lastFromPhone: Date?, now: Date) -> Date? {
        guard let lastFromPhone, now.timeIntervalSince(lastFromPhone) > staleAfter else { return nil }
        return lastFromPhone
    }

    /// "No new data since Sunday 20 December, 21:40"
    static func staleTitle(_ since: Date, calendar: Calendar = .current) -> String {
        let time = calendar.dateComponents([.hour, .minute], from: since)
        return "No new data since \(Fmt.longDate(DayMath.day(of: since, calendar: calendar))), \(Fmt.hhmm(minutes: (time.hour ?? 0) * 60 + (time.minute ?? 0)))"
    }

    static func ago(_ date: Date, now: Date) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        if minutes < 48 * 60 { return "\(minutes / 60) h ago" }
        return "\(minutes / 1440) days ago"
    }

    /// "14:32" today, otherwise "20 Dec, 21:40".
    static func clock(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let time = Fmt.hhmm(minutes: (c.hour ?? 0) * 60 + (c.minute ?? 0))
        let day = DayMath.day(of: date, calendar: calendar)
        return day == DayMath.day(of: now, calendar: calendar) ? time : "\(Fmt.dayMonth(day)), \(time)"
    }
}
