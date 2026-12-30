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
        let n = bucket.workouts.reduce(0.0) { total, w in total + (w.exercises ?? []).reduce(0.0) { $0 + weightedSets($1, muscle: muscle) } }
        guard period.unit == .month else { return n }
        let days = min(bucket.end, asOf, period.end) - max(bucket.start, period.start) + 1
        return n / max(1, Double(days) / 7)
    }

    // The same rules as the server's (mac-dashboard.js), so the groups fill with an older server too.
    // The first rule that fits wins: "leg raise" is core before it is legs, "leg curl" is legs before it is arms.
    private static let muscleRules: [(String, String)] = [
        ("Core", #"\babs?\b|abdominal|crunch|plank|oblique|leg raise|sit.?up|\bcore\b|torso|around the world"#),
        ("Glutes", #"glute|hip thrust|abduct"#),
        ("Legs", #"\bleg|quad|hamstring|cal(f|ves)|squat|lunge|deadlift|adduct"#),
        ("Shoulders", #"shoulder|delt|lat(eral)? raise|overhead press|military press|face pull"#),
        ("Arms", #"bicep|tricep|curl|forearm|pushdown|\bdips?\b|skull.?crusher|overhead ext|^arms?$"#),
        ("Chest", #"chest|\bpec|bench|\bfly|push.?up|floor press"#),
        ("Back", #"\brow|\blats?\b|pull|\bback\b|trap|rhomboid"#),
    ]

    /// Groups that clearly work along in an exercise, by its name. The same rules as the server.
    private static let secondaryRules: [(String, [String])] = [
        (#"deadlift"#, ["Glutes", "Back"]),
        (#"squat|lunge|leg press"#, ["Glutes"]),
        (#"hip thrust"#, ["Legs"]),
        (#"pull.?over"#, ["Chest"]),
        (#"straight arm"#, []),
        (#"rear ?delt|reverse fly|face pull"#, ["Back"]),
        (#"\bfly"#, []),
        (#"\brow|pull.?down|pull.?up|chin.?up|\bpull\b"#, ["Arms"]),
        (#"\bdips?\b"#, ["Chest", "Shoulders"]),
        (#"shoulder press|overhead press|military press"#, ["Arms"]),
        (#"chest|bench|floor press|push.?up"#, ["Arms", "Shoulders"]),
    ]

    /// A set counts whole for the main group of its exercise and this much for a secondary one.
    static let secondaryWeight = 0.5

    /// The secondary muscle groups of an exercise, never its main group.
    static func secondaryMuscles(name: String, main: String) -> [String] {
        guard !main.isEmpty else { return [] }
        let text = name.lowercased()
        let groups = secondaryRules.first { text.range(of: $0.0, options: .regularExpression) != nil }?.1 ?? []
        return groups.filter { $0 != main }
    }

    /// The sets an exercise adds to a muscle group: all of them for its main group, half for a secondary one.
    static func weightedSets(_ e: LiftEntry, muscle: String) -> Double {
        e.muscle == muscle ? Double(e.sets) : e.secondary.contains(muscle) ? Double(e.sets) * secondaryWeight : 0
    }

    /// Sets for a muscle group in a period, split in direct and secondary (not weighted).
    static func setParts(_ log: [DashWorkout], muscle: String, period p: Period) -> (direct: Int, secondary: Int) {
        var direct = 0, secondary = 0
        for w in log where w.sport == .strength && w.day >= p.start && w.day <= p.end {
            for e in w.exercises ?? [] {
                if e.muscle == muscle { direct += e.sets } else if e.secondary.contains(muscle) { secondary += e.sets }
            }
        }
        return (direct, secondary)
    }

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

    /// Sets for a muscle group in a period, as sets per week: a period of a week or less is not scaled,
    /// so today and this week show the sets done so far.
    static func setsPerWeek(_ log: [DashWorkout], muscle: String, period p: Period) -> Double {
        let sets = log.filter { $0.sport == .strength && $0.day >= p.start && $0.day <= p.end }
            .reduce(0.0) { total, w in total + (w.exercises ?? []).reduce(0.0) { $0 + weightedSets($1, muscle: muscle) } }
        let days = Double(p.end - p.start + 1)
        return days <= 7 ? sets : sets / (days / 7)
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
