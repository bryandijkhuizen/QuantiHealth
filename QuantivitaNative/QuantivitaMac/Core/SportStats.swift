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
