import Foundation

/// Which heart metric a Trend/Overview screen is showing — shared by Heart's own screens
/// (HeartHome/HeartTrend) and every other place in the app that deep-links into one.
enum HeartMetric: String, CaseIterable, Hashable, Identifiable {
    case restingHeartRate, hrv, walking, heartRate, cardioRecovery, vo2Max, sleepingAverage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .restingHeartRate: return "Resting heart rate"
        case .hrv: return "Heart rate variability"
        case .walking: return "Walking heart rate"
        case .heartRate: return "Heart rate"
        case .cardioRecovery: return "Cardio recovery"
        case .vo2Max: return "VO₂ max"
        case .sleepingAverage: return "Sleeping heart rate"
        }
    }

    var chipLabel: String {
        switch self {
        case .restingHeartRate: return "Resting"
        case .hrv: return "HRV"
        case .walking: return "Walking"
        case .heartRate: return "Heart rate"
        case .cardioRecovery: return "Recovery"
        case .vo2Max: return "VO₂ max"
        case .sleepingAverage: return "Sleeping"
        }
    }

    var unit: String {
        switch self {
        case .hrv: return "ms"
        case .vo2Max: return "ml/kg·min"
        default: return "bpm"
        }
    }

    var goodDirection: BiomarkerGoodDirection {
        switch self {
        case .restingHeartRate: return .lowerIsBetter
        default: return .higherIsBetter
        }
    }

    /// Only these four appear as chips on HeartTrend (45) — heart rate's own bars show a
    /// range rather than a line/band, so it has no "normal range" baseline like the others.
    static var trendChips: [HeartMetric] { [.restingHeartRate, .hrv, .walking, .heartRate] }

    var explanation: String {
        switch self {
        case .restingHeartRate: return "Your heart rate while sitting still and awake. A lower trend usually means better fitness; a sudden rise can point to illness, stress or poor sleep."
        case .hrv: return "Variation between heartbeats, measured overnight (SDNN). Higher than your own normal means you recovered well. Compare with yourself, not with others."
        case .walking: return "Your average heart rate while walking. It drops slowly as your fitness improves."
        case .heartRate: return "Each bar runs from the lowest to the highest heart rate of that day, week or month. Tall bars on training days are normal."
        case .cardioRecovery: return "How much your heart rate drops in the minute after a workout ends. A bigger drop usually means better cardiovascular fitness."
        case .vo2Max: return "An estimate of your aerobic fitness from Apple Watch. Rises slowly with consistent training."
        case .sleepingAverage: return "Your average heart rate while asleep, from last night's sleep session."
        }
    }
}

/// D/W/M/6M/Y period, shared across HeartHome (42), HeartDay (43 — only D renders there, the
/// others redirect to HeartTrend), HeartHour (44, which also shows H) and HeartTrend (45),
/// plus the period picker in the HeartFilter sheet (46). The same `RDSegmentedControl<HeartPeriod>`
/// bound to this one enum on every screen is what keeps the picker identical everywhere,
/// rather than a bespoke wrapper component.
enum HeartPeriod: String, CaseIterable, Hashable, Codable {
    case hour = "H", day = "D", week = "W", month = "M", sixMonth = "6M", year = "Y"

    static var dayScreenCases: [HeartPeriod] { [.day, .week, .month, .sixMonth, .year] }
    static var hourScreenCases: [HeartPeriod] { [.hour, .day, .week, .month, .sixMonth, .year] }
    static var trendScreenCases: [HeartPeriod] { [.week, .month, .sixMonth, .year] }

    /// What one bucket represents when this period is shown as a trend ("average per day").
    var bucketNoun: String {
        switch self {
        case .hour: return "minute"
        case .day: return "hour"
        case .week, .month: return "day"
        case .sixMonth: return "week"
        case .year: return "month"
        }
    }
}

/// The situation a heart-rate reading was taken in — HealthKit's motion context plus sleep
/// and workout intervals, same four buckets as HeartDay's "By context" rows and chips.
enum HeartContext: String, CaseIterable, Hashable, Codable {
    case asleep, resting, walking, workout, mindfulness

    var label: String {
        switch self {
        case .asleep: return "Asleep"
        case .resting: return "Resting"
        case .walking: return "Walking"
        case .workout: return "Workout"
        case .mindfulness: return "Mindfulness"
        }
    }
}

enum TimeOfDay: String, CaseIterable, Hashable, Codable {
    case night, morning, afternoon, evening

    var label: String {
        switch self {
        case .night: return "Night"
        case .morning: return "Morning"
        case .afternoon: return "Afternoon"
        case .evening: return "Evening"
        }
    }

    var hourRange: Range<Int> {
        switch self {
        case .night: return 0..<6
        case .morning: return 6..<12
        case .afternoon: return 12..<18
        case .evening: return 18..<24
        }
    }

    static func of(hour: Int) -> TimeOfDay {
        allCases.first { $0.hourRange.contains(hour) } ?? .night
    }
}

enum DayFilter: String, Hashable, Codable {
    case all, weekdays, weekend, trainingDays, restDays
}

/// One classified heart-rate reading — the unit HeartDay/HeartHour/filtering operate on.
/// `source` is the originating device's name (HKSource.name), used for the Sources filter.
struct HeartSample: Hashable {
    let date: Date
    let bpm: Double
    let context: HeartContext
    let source: String
}

/// Everything HeartFilter (46) controls, shared (as one `@Observable` in the environment)
/// across HeartDay/HeartHour/HeartTrend so filtering state survives navigating between them,
/// and persisted via AppStorage so it survives a relaunch too (§6 of the Heart details brief).
struct HeartFilterState: Codable, Equatable {
    /// Stored for the Filter sheet's "Custom" period option (date pickers); no screen reads
    /// this back into its own chart yet — a fully custom arbitrary-range Trend view is out
    /// of scope for this pass, so this is persisted but not otherwise consumed.
    var customRange: DateInterval?
    var situations: Set<HeartContext> = Set(HeartContext.allCases)
    var timesOfDay: Set<TimeOfDay> = Set(TimeOfDay.allCases)
    var days: DayFilter = .all
    var minBpm: Double = 30
    var maxBpm: Double = 220
    var excludedSources: Set<String> = []
    var excludeWorkoutsFromAverages: Bool = false

    static let `default` = HeartFilterState()

    var isDefault: Bool { self == .default }

    var activeCount: Int {
        var n = 0
        if situations != Set(HeartContext.allCases) { n += 1 }
        if timesOfDay != Set(TimeOfDay.allCases) { n += 1 }
        if days != .all { n += 1 }
        if minBpm != Self.default.minBpm || maxBpm != Self.default.maxBpm { n += 1 }
        if !excludedSources.isEmpty { n += 1 }
        if excludeWorkoutsFromAverages { n += 1 }
        return n
    }

    /// Short removable chips shown above HeartTrend's chart (§7).
    var activeChips: [(key: String, label: String)] {
        var chips: [(String, String)] = []
        if situations != Set(HeartContext.allCases) {
            chips.append(("situations", situations.map(\.label).sorted().joined(separator: ", ")))
        }
        if timesOfDay != Set(TimeOfDay.allCases) {
            chips.append(("timesOfDay", timesOfDay.map(\.label).sorted().joined(separator: ", ")))
        }
        if days != .all {
            let label: String
            switch days {
            case .weekdays: label = "Weekdays"
            case .weekend: label = "Weekend"
            case .trainingDays: label = "Training days"
            case .restDays: label = "Rest days"
            case .all: label = ""
            }
            chips.append(("days", label))
        }
        if minBpm != Self.default.minBpm || maxBpm != Self.default.maxBpm {
            chips.append(("bpm", "\(Int(minBpm))–\(Int(maxBpm)) bpm"))
        }
        if excludeWorkoutsFromAverages {
            chips.append(("excludeWorkouts", "No workouts"))
        }
        return chips
    }

    mutating func remove(_ key: String) {
        switch key {
        case "situations": situations = Set(HeartContext.allCases)
        case "timesOfDay": timesOfDay = Set(TimeOfDay.allCases)
        case "days": days = .all
        case "bpm": minBpm = Self.default.minBpm; maxBpm = Self.default.maxBpm
        case "excludeWorkouts": excludeWorkoutsFromAverages = false
        default: break
        }
    }

    func matches(_ sample: HeartSample, calendar: Calendar = .current, isTrainingDay: (Date) -> Bool = { _ in false }) -> Bool {
        guard situations.contains(sample.context) else { return false }
        guard sample.bpm >= minBpm, sample.bpm <= maxBpm else { return false }
        guard !excludedSources.contains(sample.source) else { return false }
        if excludeWorkoutsFromAverages, sample.context == .workout { return false }
        let hour = calendar.component(.hour, from: sample.date)
        guard timesOfDay.contains(.of(hour: hour)) else { return false }
        switch days {
        case .all: break
        case .weekdays: if calendar.isDateInWeekend(sample.date) { return false }
        case .weekend: if !calendar.isDateInWeekend(sample.date) { return false }
        case .trainingDays: if !isTrainingDay(sample.date) { return false }
        case .restDays: if isTrainingDay(sample.date) { return false }
        }
        return true
    }
}

/// Min/max/avg/count over one bucket (hour, day, week or month) — what
/// `HKStatisticsCollectionQuery` produces and what HeartDay/HeartTrend chart from, without
/// ever loading raw samples for anything but HeartHour. `nil` fields mean "no data", never 0.
struct HeartAggregate: Hashable {
    let start: Date
    let end: Date
    var min: Double?
    var max: Double?
    var average: Double?
    /// Real reading count only where the aggregate came from raw samples (HeartDay's hourly
    /// bars, HeartHour's per-block rows); 0 for week/month/6-month/year bars, which are built
    /// from `HKStatisticsCollectionQuery` and never load the raw samples needed to count them
    /// — `hasData`, not `count`, is what those should be judged by.
    var count: Int = 0

    var hasData: Bool { min != nil }
}

/// Heart's own push destinations, added as a case on the existing `RDHealthRoute`
/// (RDAppShell.swift) so every entry point in the app (§1 of the Heart details brief) pushes
/// through the same `.navigationDestination(for: RDHealthRoute.self)` already there. Carrying
/// metric/period/date context means the destination always lands on the right data, and
/// popping back leaves the pushing screen's own selection untouched.
enum HeartRoute: Hashable {
    case overview
    case day(Date)
    case hour(DateInterval)
    case trend(metric: HeartMetric, period: HeartPeriod, selected: Date?)
}
