import Foundation

/// Pure, unit-testable formatting/bucketing for the outdoor-activity detail screen (dec11
/// handoff part 4) — kept separate from HealthKitService's HealthKit-dependent code, same
/// split as WorkoutFidelity, so these can be tested without a real HKHealthStore.
enum OutdoorActivityMetrics {
    /// "7:19 /km" for running/walking splits; "—" when the input can't produce a sane pace
    /// (zero/negative distance or duration, or a non-finite result).
    static func formatPace(secondsPerKm: Double) -> String {
        guard secondsPerKm.isFinite, secondsPerKm > 0 else { return "—" }
        let totalSeconds = Int(secondsPerKm.rounded())
        return String(format: "%d:%02d /km", totalSeconds / 60, totalSeconds % 60)
    }

    static func paceSecondsPerKm(distanceMeters: Double, durationSeconds: Double) -> Double? {
        guard distanceMeters > 0, durationSeconds > 0 else { return nil }
        let value = durationSeconds / (distanceMeters / 1000)
        return value.isFinite ? value : nil
    }

    /// "29.3 km/h" for cycling splits; "—" when the input can't produce a sane speed.
    static func formatSpeedKmh(_ kmh: Double) -> String {
        guard kmh.isFinite, kmh > 0 else { return "—" }
        return String(format: "%.1f km/h", kmh)
    }

    static func speedKmh(distanceMeters: Double, durationSeconds: Double) -> Double? {
        guard distanceMeters > 0, durationSeconds > 0 else { return nil }
        let value = (distanceMeters / 1000) / (durationSeconds / 3600)
        return value.isFinite ? value : nil
    }

    /// Merges every `groupSize` consecutive km splits into one (summed distance/duration) —
    /// HealthKitService.routeSplits always produces 1 km splits; cycling wants 5 km ones
    /// (spec: "ride per 5 km"). A trailing partial group (fewer than groupSize splits left)
    /// is dropped rather than shown as a short, misleadingly-labeled "5 km" split.
    static func groupSplits(_ splits: [WorkoutTelemetry.Split], every groupSize: Int) -> [WorkoutTelemetry.Split] {
        guard groupSize > 1 else { return splits }
        var result: [WorkoutTelemetry.Split] = []
        var index = 0
        while index + groupSize <= splits.count {
            let group = splits[index..<(index + groupSize)]
            result.append(.init(
                distanceMeters: group.reduce(0) { $0 + $1.distanceMeters },
                durationSeconds: group.reduce(0) { $0 + $1.durationSeconds }
            ))
            index += groupSize
        }
        return result
    }

    /// Minutes spent in each of the standard 5 heart-rate zones (Z1 50–60% max, Z2 60–70%,
    /// Z3 70–80%, Z4 80–90%, Z5 90–100%+), each sample weighted by its own duration — same
    /// duration-weighting principle as WorkoutFidelity.weightedAverageHeartRate, since
    /// HealthKit heart-rate samples are not evenly spaced. A sample below 50% of max (or a
    /// non-positive maxHeartRate) isn't assigned to any zone.
    static func heartRateZoneMinutes(samples: [WorkoutTelemetry.HeartRate], maxHeartRate: Double) -> [Int: Double] {
        guard maxHeartRate > 0 else { return [:] }
        let formatter = ISO8601DateFormatter()
        var minutesByZone: [Int: Double] = [:]
        for sample in samples {
            guard let start = formatter.date(from: sample.time) else { continue }
            let end = sample.endTime.flatMap(formatter.date(from:)) ?? start
            let minutes = max(0, end.timeIntervalSince(start)) / 60
            guard minutes > 0 else { continue }
            let fraction = sample.bpm / maxHeartRate
            guard fraction >= 0.5 else { continue }
            let zone = min(5, max(1, Int((fraction * 10).rounded(.down)) - 4))
            minutesByZone[zone, default: 0] += minutes
        }
        return minutesByZone
    }
}
