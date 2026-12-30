import Foundation

/// Totals and averages over a list of workouts.
enum Stats {
    static func sum(_ ws: [DashWorkout], _ f: (DashWorkout) -> Double?) -> Double {
        ws.reduce(0) { $0 + (f($1) ?? 0) }
    }

    static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    static func distance(_ ws: [DashWorkout]) -> Double { sum(ws) { $0.distanceKm } }
    static func seconds(_ ws: [DashWorkout]) -> Double { sum(ws) { $0.seconds } }
    static func volume(_ ws: [DashWorkout]) -> Double { sum(ws) { $0.volumeKg } }

    /// Average pace in seconds per km: total time over total distance, not the mean of each run's pace.
    static func pace(_ ws: [DashWorkout]) -> Double? {
        let ws = ws.filter { $0.distanceKm != nil }
        let km = distance(ws)
        return km > 0 ? seconds(ws) / km : nil
    }

    /// Average speed in km/h: total distance over total time.
    static func speed(_ ws: [DashWorkout]) -> Double? {
        let ws = ws.filter { $0.distanceKm != nil }
        let s = seconds(ws)
        return s > 0 ? distance(ws) / s * 3600 : nil
    }

    /// Average heart rate weighted by time. Workouts without heart rate are left out.
    static func heartRate(_ ws: [DashWorkout]) -> Double? { weighted(ws) { $0.heartRate } }

    /// Time-weighted average of any value, over the workouts that have it.
    static func weighted(_ ws: [DashWorkout], _ f: (DashWorkout) -> Double?) -> Double? {
        var total = 0.0, time = 0.0
        for w in ws {
            guard let v = f(w) else { continue }
            total += v * w.seconds
            time += w.seconds
        }
        return time > 0 ? total / time : nil
    }

    /// Seconds per heart rate zone, summed. Workouts without zones add nothing.
    static func zoneSeconds(_ ws: [DashWorkout]) -> [Double] {
        (0..<5).map { i in sum(ws) { w in w.zoneSeconds.flatMap { i < $0.count ? $0[i] : nil } } }
    }
}

/// Best times from kilometre splits.
enum BestEfforts {
    static let halfMarathonKm = 21.0975

    struct Best: Equatable {
        var seconds: Double
        var workout: DashWorkout
    }

    /// The fastest run of `km` consecutive full kilometres inside one run.
    static func effort(_ w: DashWorkout, km: Int) -> Double? {
        guard let splits = w.kmSplits, km > 0, splits.count >= km else { return nil }
        var window = splits[0..<km].reduce(0, +)
        var best = window
        for i in km..<splits.count {
            window += splits[i] - splits[i - km]
            best = min(best, window)
        }
        return best
    }

    /// A half marathon time, scaled from a run of at least that distance.
    static func halfMarathon(_ w: DashWorkout) -> Double? {
        guard let km = w.distanceKm, km >= halfMarathonKm else { return nil }
        return Fmt.round(w.seconds * halfMarathonKm / km)
    }

    static func best(_ ws: [DashWorkout], _ effort: (DashWorkout) -> Double?) -> Best? {
        var best: Best?
        for w in ws {
            guard let t = effort(w), t > 0 else { continue }
            if best == nil || t < best!.seconds { best = Best(seconds: t, workout: w) }
        }
        return best
    }

    static func best(_ ws: [DashWorkout], km: Int) -> Best? { best(ws) { effort($0, km: km) } }
    static func bestHalfMarathon(_ ws: [DashWorkout]) -> Best? { best(ws, halfMarathon) }
}

/// Trend of a value over time.
enum Trend {
    struct Point: Equatable {
        var day: Double
        var value: Double
    }

    /// A straight line through the workouts for short periods; monthly averages for long ones.
    /// Fewer than 5 workouts give no trend. A month with fewer than 2 workouts leaves a gap (nil).
    /// `workouts` must be oldest first.
    static func line(_ workouts: [DashWorkout], value: (DashWorkout) -> Double?, period: Period, data: TrainingData) -> [Point?] {
        let ws = workouts.filter { value($0) != nil }
        guard ws.count >= 5 else { return [] }
        if !period.isLong {
            let n = Double(ws.count)
            let mx = ws.reduce(0.0) { $0 + Double($1.day) } / n
            let my = ws.reduce(0.0) { $0 + value($1)! } / n
            let sxx = ws.reduce(0.0) { $0 + pow(Double($1.day) - mx, 2) }
            guard sxx > 0 else { return [] }
            let k = ws.reduce(0.0) { $0 + (Double($1.day) - mx) * (value($1)! - my) } / sxx
            return [ws.first!.day, ws.last!.day].map { Point(day: Double($0), value: my + k * (Double($0) - mx)) }
        }
        return data.buckets(ws, period, unit: .month).map { b in
            guard b.workouts.count >= 2 else { return nil }
            let n = Double(b.workouts.count)
            return Point(day: b.workouts.reduce(0.0) { $0 + Double($1.day) } / n,
                         value: b.workouts.reduce(0.0) { $0 + value($1)! } / n)
        }
    }
}
