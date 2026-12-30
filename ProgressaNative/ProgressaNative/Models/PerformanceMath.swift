import Foundation

/// Best power for one duration window across rides (power curve).
struct PowerBest: Identifiable, Equatable {
    let seconds: Int
    let watts: Double
    let date: Date
    var id: Int { seconds }
    var label: String { PerformanceMath.durationLabel(seconds) }
}

/// Fastest time for one distance across runs (pace curve).
struct PaceBest: Identifiable, Equatable {
    let kilometers: Int
    let seconds: Double
    let date: Date
    /// True when it comes from a whole run's average pace, not from consecutive splits.
    let isEstimate: Bool
    var id: Int { kilometers }
    var paceSecondsPerKm: Double { seconds / Double(kilometers) }
}

/// Aerobic efficiency of one steady workout: output per heartbeat.
/// Runs: metres per minute per bpm. Rides: watts (normalized when known) per bpm.
struct EfficiencyPoint: Identifiable, Equatable {
    let date: Date
    let value: Double
    let workoutId: String
    var id: String { workoutId }
}

/// Fastest times, power curve and aerobic efficiency. Moved here from Quantivita unchanged, so both
/// apps give the same numbers for the same workouts.
enum PerformanceMath {
    /// Same windows the server computes per ride (strava-enrichment.js).
    static let powerWindows = [5, 60, 300, 1200, 3600]
    static let paceDistances = [1, 5, 10, 21]
    /// A split shorter than this is a partial last split, not a full kilometre.
    static let fullSplitMeters = 950.0
    /// Efficiency only means something on steady efforts of at least this long.
    static let minimumEfficiencyMinutes = 20.0

    static func isRide(_ workout: AnalysisWorkout) -> Bool { workout.typeCode == 3 }
    static func isRun(_ workout: AnalysisWorkout) -> Bool { workout.typeCode == 1 }

    static func powerCurve(_ workouts: [AnalysisWorkout]) -> [PowerBest] {
        powerWindows.compactMap { window in
            var best: PowerBest?
            for workout in workouts where isRide(workout) {
                guard let entry = workout.stravaPower?.bestPowerWatts?[String(window)],
                      let watts = entry, watts > 0 else { continue }
                if watts > (best?.watts ?? 0) { best = PowerBest(seconds: window, watts: watts, date: workout.startTime) }
            }
            return best
        }
    }

    static func paceBests(_ workouts: [AnalysisWorkout]) -> [PaceBest] {
        paceDistances.compactMap { kilometers in
            var best: PaceBest?
            for workout in workouts where isRun(workout) {
                if let seconds = fastestSplitWindow(workout.kilometerSplits, kilometers: kilometers),
                   seconds < (best?.seconds ?? .infinity) {
                    best = PaceBest(kilometers: kilometers, seconds: seconds, date: workout.startTime, isEstimate: false)
                } else if workout.kilometerSplits.isEmpty,
                          workout.distanceMeters >= Double(kilometers) * 1000, workout.durationMinutes > 0 {
                    let seconds = workout.durationMinutes * 60 / (workout.distanceMeters / 1000) * Double(kilometers)
                    if seconds < (best?.seconds ?? .infinity) {
                        best = PaceBest(kilometers: kilometers, seconds: seconds, date: workout.startTime, isEstimate: true)
                    }
                }
            }
            return best
        }
    }

    /// Fastest sum of `kilometers` consecutive full 1 km splits.
    static func fastestSplitWindow(_ splits: [KilometerSplit], kilometers: Int) -> Double? {
        let durations = splits.filter { $0.distanceMeters >= fullSplitMeters && $0.durationSeconds > 0 }.map(\.durationSeconds)
        guard kilometers > 0, durations.count >= kilometers else { return nil }
        var window = durations.prefix(kilometers).reduce(0, +)
        var best = window
        for index in kilometers..<durations.count {
            window += durations[index] - durations[index - kilometers]
            best = min(best, window)
        }
        return best
    }

    static func efficiency(_ workouts: [AnalysisWorkout], rides: Bool) -> [EfficiencyPoint] {
        workouts.compactMap { workout -> EfficiencyPoint? in
            guard rides ? isRide(workout) : isRun(workout), workout.durationMinutes >= minimumEfficiencyMinutes else { return nil }
            let heartRate = workout.averageHeartRate > 0 ? workout.averageHeartRate : (workout.stravaPower?.averageHeartRate ?? 0)
            guard heartRate > 0 else { return nil }
            if rides {
                let power = workout.stravaPower?.normalizedPowerWatts ?? workout.normalizedPowerWatts ?? workout.avgPowerWatts ?? 0
                guard power > 0 else { return nil }
                return EfficiencyPoint(date: workout.startTime, value: power / heartRate, workoutId: workout.id)
            }
            guard workout.distanceMeters > 0 else { return nil }
            let metersPerMinute = workout.distanceMeters / workout.durationMinutes
            return EfficiencyPoint(date: workout.startTime, value: metersPerMinute / heartRate, workoutId: workout.id)
        }
        .sorted { $0.date < $1.date }
    }

    /// Change of the fitted line from first to last point, in percent; nil under 4 points.
    static func trendPercent(_ points: [EfficiencyPoint]) -> Double? {
        guard points.count >= 4, let first = points.first, let last = points.last, last.date > first.date else { return nil }
        let xs = points.map { $0.date.timeIntervalSince(first.date) }
        let ys = points.map(\.value)
        let meanX = xs.reduce(0, +) / Double(xs.count), meanY = ys.reduce(0, +) / Double(ys.count)
        let denominator = xs.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
        guard denominator > 0 else { return nil }
        let slope = zip(xs, ys).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) } / denominator
        let start = meanY - slope * meanX
        let end = start + slope * last.date.timeIntervalSince(first.date)
        guard start > 0 else { return nil }
        return (end - start) / start * 100
    }

    static func durationLabel(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds)s" : seconds < 3600 ? "\(seconds / 60) min" : "\(seconds / 3600) h"
    }

    static func formatTime(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let hours = total / 3600, minutes = (total % 3600) / 60, secs = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }

    static func formatPace(secondsPerKm: Double) -> String {
        guard secondsPerKm.isFinite, secondsPerKm > 0 else { return "—" }
        let total = Int(secondsPerKm.rounded())
        return String(format: "%d:%02d /km", total / 60, total % 60)
    }
}
