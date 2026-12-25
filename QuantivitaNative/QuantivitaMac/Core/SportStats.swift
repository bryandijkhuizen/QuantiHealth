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
        default: []
        }
    }

    static func keep(_ sport: Sport, _ key: String?) -> ((DashWorkout) -> Bool)? {
        switch (sport, key) {
        case (.cycling, "out"): { $0.indoor != true }
        case (.cycling, "in"): { $0.indoor == true }
        case (.skating, "ice"): { $0.onIce == true }
        case (.skating, "road"): { $0.onIce != true }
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
