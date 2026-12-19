import Foundation

/// One sample on a workout's shared time axis: minutes since the workout started.
struct WorkoutSeriesPoint: Identifiable, Equatable {
    let minute: Double
    let value: Double
    var id: Double { minute }
}

/// A workout's time series on one minute axis, so pace, heart rate and power can share a
/// scrubber (Insights phase 2: linked workout charts).
struct LinkedWorkoutSeries: Equatable {
    /// Pace in seconds per km (runs, walks, hikes) or speed in km/h (rides).
    var pace: [WorkoutSeriesPoint] = []
    var heartRate: [WorkoutSeriesPoint] = []
    var power: [WorkoutSeriesPoint] = []
    var durationMinutes: Double = 0

    var isEmpty: Bool { pace.isEmpty && heartRate.isEmpty && power.isEmpty }
}

enum WorkoutSeriesMath {
    /// Charts stay smooth and cheap to scrub with this many points per series.
    static let maximumPoints = 240
    /// Slower than this (about 33 min/km) counts as standing still, not as pace.
    static let minimumMovingSpeed = 0.5

    static func build(workout: Workout, isCycling: Bool) -> LinkedWorkoutSeries {
        let start = workout.startTime
        var series = LinkedWorkoutSeries()
        series.durationMinutes = max(workout.effectiveDurationMinutes, 0)

        let speed = (workout.telemetry?.speedSamples ?? []).compactMap { sample -> WorkoutSeriesPoint? in
            guard let date = parseDate(sample.time), sample.metersPerSecond >= minimumMovingSpeed else { return nil }
            let value = isCycling ? sample.metersPerSecond * 3.6 : 1000 / sample.metersPerSecond
            return WorkoutSeriesPoint(minute: date.timeIntervalSince(start) / 60, value: value)
        }
        series.pace = downsample(speed.filter { $0.minute >= 0 })

        let streams = workout.stravaEnrichment?.streams
        let streamTime = streams?.time?.data ?? []
        let telemetryHeartRate = (workout.telemetry?.heartRateSamples ?? []).compactMap { sample -> WorkoutSeriesPoint? in
            guard let date = parseDate(sample.time), sample.bpm > 0 else { return nil }
            return WorkoutSeriesPoint(minute: date.timeIntervalSince(start) / 60, value: sample.bpm)
        }
        if !telemetryHeartRate.isEmpty {
            series.heartRate = downsample(telemetryHeartRate.filter { $0.minute >= 0 })
        } else if let heartRate = streams?.heartrate?.data {
            series.heartRate = downsample(fromStream(heartRate, time: streamTime))
        }

        if let watts = streams?.watts?.data, !watts.isEmpty {
            series.power = downsample(fromStream(watts, time: streamTime))
        } else {
            let samples = (workout.telemetry?.powerSamples ?? []).compactMap { sample -> WorkoutSeriesPoint? in
                guard let date = parseDate(sample.time) else { return nil }
                return WorkoutSeriesPoint(minute: date.timeIntervalSince(start) / 60, value: sample.value)
            }
            series.power = downsample(samples.filter { $0.minute >= 0 })
        }

        let lastMinute = [series.pace.last?.minute, series.heartRate.last?.minute, series.power.last?.minute].compactMap { $0 }.max() ?? 0
        series.durationMinutes = max(series.durationMinutes, lastMinute)
        return series
    }

    static func fromStream(_ values: [Double], time: [Double]) -> [WorkoutSeriesPoint] {
        guard values.count == time.count else { return [] }
        return zip(time, values).map { WorkoutSeriesPoint(minute: $0 / 60, value: $1) }
    }

    /// Averages consecutive samples into at most `maximumPoints` buckets.
    static func downsample(_ points: [WorkoutSeriesPoint], maximum: Int = maximumPoints) -> [WorkoutSeriesPoint] {
        let sorted = points.sorted { $0.minute < $1.minute }
        guard sorted.count > maximum, maximum > 0 else { return sorted }
        let size = Int((Double(sorted.count) / Double(maximum)).rounded(.up))
        return stride(from: 0, to: sorted.count, by: size).map { index in
            let bucket = sorted[index..<min(index + size, sorted.count)]
            let minute = bucket.map(\.minute).reduce(0, +) / Double(bucket.count)
            let value = bucket.map(\.value).reduce(0, +) / Double(bucket.count)
            return WorkoutSeriesPoint(minute: minute, value: value)
        }
    }

    /// The sample nearest to `minute`, if one lies within `tolerance` minutes.
    static func value(at minute: Double, in points: [WorkoutSeriesPoint], tolerance: Double = 1.5) -> Double? {
        guard let nearest = points.min(by: { abs($0.minute - minute) < abs($1.minute - minute) }),
              abs(nearest.minute - minute) <= tolerance else { return nil }
        return nearest.value
    }

    static func average(_ points: [WorkoutSeriesPoint], in range: ClosedRange<Double>) -> Double? {
        let inside = points.filter { range.contains($0.minute) }
        guard !inside.isEmpty else { return nil }
        return inside.map(\.value).reduce(0, +) / Double(inside.count)
    }

    /// Each split's window in minutes since the start, from cumulative split durations.
    /// Pauses are not in the splits, so late windows drift a little on paused workouts.
    static func splitRanges(_ splits: [WorkoutTelemetry.Split]) -> [ClosedRange<Double>] {
        var elapsed = 0.0
        return splits.map { split in
            let start = elapsed
            elapsed += max(split.durationSeconds, 0) / 60
            return start...max(elapsed, start)
        }
    }

    static func parseDate(_ text: String) -> Date? {
        plainFormatter.date(from: text) ?? fractionalFormatter.date(from: text)
    }

    private static let plainFormatter = ISO8601DateFormatter()
    private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func formatClock(minutes: Double) -> String {
        let total = Int((minutes * 60).rounded())
        let hours = total / 3600, mins = (total % 3600) / 60, secs = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, mins, secs) : String(format: "%d:%02d", mins, secs)
    }
}
