import Foundation

enum Sport: String, CaseIterable, Identifiable, Hashable {
    case running, cycling, strength, skating, swimming

    var id: String { rawValue }

    var title: String {
        switch self {
        case .running: "Running"
        case .cycling: "Cycling"
        case .strength: "Strength"
        case .skating: "Skating"
        case .swimming: "Swimming"
        }
    }

    /// Strength is analysed in Progressa: here it only shows in the log and in the totals.
    var hasPage: Bool { self != .strength }
}

enum RunKind: String, CaseIterable {
    case easy, long, quality, race

    var label: String {
        switch self {
        case .easy: "Easy"
        case .long: "Long"
        case .quality: "Tempo or intervals"
        case .race: "Race"
        }
    }
}

/// A workout as the dashboard reads it. Sample data and, later, server data both map to this.
/// A field is nil when it was not measured: never zero.
struct DashWorkout: Identifiable, Equatable {
    var id: String
    var sport: Sport
    var day: Day
    /// Start time, in minutes after midnight.
    var startMinute: Int
    var title: String
    var seconds: Double
    var heartRate: Double?
    /// Active energy of the workout, in kcal.
    var energyKcal: Double?

    var distanceKm: Double?
    var climbMeters: Double?
    /// Seconds in heart rate zones 1 to 5.
    var zoneSeconds: [Double]?

    // Running
    var runKind: RunKind?
    /// Seconds per full kilometre, in order.
    var kmSplits: [Double]?

    // Cycling
    var indoor: Bool?
    var powerWatts: Double?
    var normalizedPowerWatts: Double?
    var cadence: Double?

    // Skating
    var onIce: Bool?
    var bestLapSeconds: Double?
    var lapSeconds: [Double]?

    // Swimming
    /// false in a pool, true in open water, nil when the watch did not say.
    var openWater: Bool?
    /// Seconds plus strokes for one pool length, averaged. Lower is more efficient.
    var swolf: Double?
    var poolLengthMeters: Double?
    var strokeRate: Double?

    // Strength
    var sets: Int?
    var volumeKg: Double?

    /// Arrived while the app was open; shown with a "New" tag for a moment.
    var isNew = false

    /// Seconds per kilometre, from this workout's own time and distance.
    var paceSecondsPerKm: Double? {
        guard let distanceKm, distanceKm > 0 else { return nil }
        return seconds / distanceKm
    }

    /// Seconds per 100 metres, from this workout's own time and distance.
    var paceSecondsPer100m: Double? { paceSecondsPerKm.map { $0 / 10 } }

    var speedKmh: Double? {
        guard let distanceKm, seconds > 0 else { return nil }
        return distanceKm / seconds * 3600
    }

    /// Order used everywhere: newest first.
    static func newestFirst(_ a: DashWorkout, _ b: DashWorkout) -> Bool {
        a.day != b.day ? a.day > b.day : a.startMinute > b.startMinute
    }
}

/// Everything the calculations need to know about "now".
struct TrainingData {
    /// Newest first.
    var log: [DashWorkout]
    var today: Day
    /// The last day data was received. Earlier than `today` when the iPhone has been silent.
    var asOf: Day
    /// The first day that was tracked. A period before this cannot be compared against.
    var trackingStart: Day

    var fmt: Fmt { Fmt(currentYear: DayMath.ymd(today).year) }

    func workouts(_ sport: Sport?, from: Day, to: Day, where keep: ((DashWorkout) -> Bool)? = nil) -> [DashWorkout] {
        log.filter { w in
            (sport == nil || w.sport == sport) && w.day >= from && w.day <= to && (keep?(w) ?? true)
        }
    }

    /// Sports that have at least one workout, in a fixed order.
    var sports: [Sport] { Sport.allCases.filter { s in log.contains { $0.sport == s } } }
}

struct HeartZone: Equatable {
    var name: String
    var range: String
}
