import Foundation

/// Which workouts set a new best at the moment they were done.
enum Records {
    /// The first workout with a value is the starting point, not a record.
    static func atTheTime(_ workouts: [DashWorkout], higherIsBetter: Bool, value: (DashWorkout) -> Double?) -> Set<String> {
        var out: Set<String> = [], best: Double?
        for w in workouts.sorted(by: { DashWorkout.newestFirst($1, $0) }) {
            guard let v = value(w) else { continue }
            if let b = best {
                guard higherIsBetter ? v > b : v < b else { continue }
                out.insert(w.id)
            }
            best = v
        }
        return out
    }
}

/// The filters on a sport page.
enum SportFilter {
    static func options(_ sport: Sport) -> [(key: String, title: String)] {
        switch sport {
        case .cycling: [("out", "Outdoor"), ("in", "Indoor")]
        case .skating: [("ice", "Ice"), ("road", "Road")]
        case .swimming: [("pool", "Pool"), ("open", "Open water")]
        default: []
        }
    }

    static func keep(_ sport: Sport, _ key: String?) -> ((DashWorkout) -> Bool)? {
        switch (sport, key) {
        case (.cycling, "out"): { $0.indoor != true }
        case (.cycling, "in"): { $0.indoor == true }
        case (.skating, "ice"): { $0.onIce == true }
        case (.skating, "road"): { $0.onIce != true }
        case (.swimming, "pool"): { $0.openWater != true }
        case (.swimming, "open"): { $0.openWater == true }
        default: nil
        }
    }
}

enum StrengthStats {
    static let muscles = ["Chest", "Back", "Shoulders", "Arms", "Legs", "Glutes", "Core"]

    /// Sets for a muscle group in a week, or the weekly average in a month.
    /// A month that is not complete is averaged over the days that were tracked.
    static func sets(_ bucket: Bucket, muscle: String, period: Period, asOf: Day) -> Double {
        let n = Double(bucket.workouts.reduce(0) { total, w in total + (w.exercises ?? []).filter { $0.muscle == muscle }.reduce(0) { $0 + $1.sets } })
        guard period.unit == .month else { return n }
        let days = min(bucket.end, asOf, period.end) - max(bucket.start, period.start) + 1
        return n / max(1, Double(days) / 7)
    }

    // The same rules as the server's (mac-dashboard.js), so the groups fill with an older server too.
    // The first rule that fits wins: "leg raise" is core before it is legs, "leg curl" is legs before it is arms.
    private static let muscleRules: [(String, String)] = [
        ("Core", #"\babs?\b|abdominal|crunch|plank|oblique|leg raise|sit.?up|\bcore\b"#),
        ("Glutes", #"glute|hip thrust|abduct"#),
        ("Legs", #"\bleg|quad|hamstring|cal(f|ves)|squat|lunge|deadlift|adduct"#),
        ("Shoulders", #"shoulder|delt|lateral raise|overhead press|military press|face pull"#),
        ("Arms", #"bicep|tricep|curl|forearm|pushdown|\bdips?\b|\barms?\b"#),
        ("Chest", #"chest|\bpec|bench|\bfly|push.?up"#),
        ("Back", #"\brow|\blats?\b|pull|\bback\b|trap|rhomboid"#),
    ]

    /// The muscle group of an exercise: the stored one, and without one the group its name points to.
    static func muscleGroup(stored: String?, name: String) -> String {
        func from(_ text: String?) -> String? {
            guard let text = text?.lowercased(), !text.isEmpty else { return nil }
            return muscleRules.first { text.range(of: $0.1, options: .regularExpression) != nil }?.0
        }
        return from(stored) ?? from(name) ?? ""
    }

    /// How the sets of the last weeks compare with a common rule of thumb for building muscle.
    enum Volume: String {
        case none = "None", low = "Low", below = "Below", onTrack = "On track", high = "High"
        /// Sets per week from which a group counts as on track, and above which it is a lot.
        static let target = 10.0, ceiling = 20.0

        static func of(_ setsPerWeek: Double) -> Volume {
            switch setsPerWeek {
            case ..<0.5: .none
            case ..<(target / 2): .low
            case ..<target: .below
            case ...ceiling: .onTrack
            default: .high
            }
        }
    }

    /// The weeks the status of a muscle group is worked out over.
    enum VolumeWindow: String, CaseIterable, Identifiable {
        case thisWeek = "This week", lastWeek = "Last week", last4 = "Last 4 weeks", last12 = "Last 12 weeks"
        var id: String { rawValue }

        /// First and last day, and the number of weeks the sets are divided by. This week runs up to today and is not complete.
        func range(asOf: Day) -> (start: Day, end: Day, weeks: Int) {
            let monday = DayMath.weekStart(asOf)
            switch self {
            case .thisWeek: return (monday, asOf, 1)
            case .lastWeek: return (monday - 7, monday - 1, 1)
            case .last4: return (monday - 28, monday - 1, 4)
            case .last12: return (monday - 84, monday - 1, 12)
            }
        }
    }

    /// Sets per week for a muscle group: the sets in the window, divided by its number of weeks.
    static func setsPerWeek(_ log: [DashWorkout], muscle: String, window: VolumeWindow, asOf: Day) -> Double {
        let r = window.range(asOf: asOf)
        let sets = log.filter { $0.sport == .strength && $0.day >= r.start && $0.day <= r.end }
            .reduce(0) { total, w in total + (w.exercises ?? []).filter { $0.muscle == muscle }.reduce(0) { $0 + $1.sets } }
        return Double(sets) / Double(r.weeks)
    }

    /// One exercise over a period.
    struct Lift: Identifiable, Equatable {
        var name: String
        var muscle: String
        var last: LiftEntry
        var lastDay: Day
        var first: LiftEntry
        var count: Int

        var id: String { name }
        /// Change in estimated 1RM within the period; nil when it was done once.
        var change: Double? { count > 1 && !bodyweight ? last.estimatedMax - first.estimatedMax : nil }
        /// Done without weight, so there is no 1RM to estimate or chart.
        var bodyweight: Bool { last.bodyweight }
    }

    /// - Parameter sessions: newest first.
    static func lifts(_ sessions: [DashWorkout]) -> [Lift] {
        var order: [String] = [], byName: [String: Lift] = [:]
        for w in sessions {
            for e in w.exercises ?? [] {
                if var lift = byName[e.name] {
                    lift.first = e
                    lift.count += 1
                    byName[e.name] = lift
                } else {
                    order.append(e.name)
                    byName[e.name] = Lift(name: e.name, muscle: e.muscle, last: e, lastDay: w.day, first: e, count: 1)
                }
            }
        }
        return order.compactMap { byName[$0] }
    }
}

enum CyclingStats {
    struct Best: Identifiable, Equatable {
        var label: String
        var value: Double
        var workout: DashWorkout
        /// Also the best of everything that was tracked.
        var isRecord: Bool

        var id: String { label }
    }

    /// The highest value in the period, and whether nothing in the whole log beats it.
    static func best(_ label: String, in rides: [DashWorkout], all: [DashWorkout], value: (DashWorkout) -> Double?) -> Best? {
        guard let top = rides.filter({ value($0) != nil }).max(by: { value($0)! < value($1)! }), let v = value(top) else { return nil }
        return Best(label: label, value: v, workout: top, isRecord: all.allSatisfy { (value($0) ?? -.infinity) <= v })
    }
}

enum SkatingStats {
    /// Trends and comparisons start at this many sessions.
    static let minimumSessions = 4

    static func middleLap(_ laps: [Double]) -> Double? {
        laps.isEmpty ? nil : laps.sorted()[laps.count >> 1]
    }
}
