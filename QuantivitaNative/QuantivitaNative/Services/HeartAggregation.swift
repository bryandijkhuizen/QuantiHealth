import Foundation

/// Pure, unit-testable bucketing/classification/baseline math for the Heart details feature
/// — kept separate from HeartMetricsService's HealthKit-dependent queries, same split as
/// OutdoorActivityMetrics/WorkoutFidelity, so this can be tested without a real HKHealthStore.
enum HeartAggregation {
    /// Buckets classified samples into 24 hourly `HeartAggregate`s for the given local day.
    /// Uses `calendar`'s own hour boundaries (not fixed 3600s arithmetic), so a 23- or
    /// 25-hour day at a DST transition still produces exactly as many buckets as that day
    /// actually has hours, each correctly bounded.
    static func hourlyAggregates(samples: [HeartSample], day: Date, calendar: Calendar = .current) -> [HeartAggregate] {
        let dayStart = calendar.startOfDay(for: day)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        var bucketStarts: [Date] = []
        var cursor = dayStart
        while cursor < dayEnd {
            bucketStarts.append(cursor)
            guard let next = calendar.date(byAdding: .hour, value: 1, to: cursor) else { break }
            cursor = next
        }
        return bucketStarts.map { start in
            let end = calendar.date(byAdding: .hour, value: 1, to: start) ?? start
            return aggregate(of: samples.filter { $0.date >= start && $0.date < end }, start: start, end: end)
        }
    }

    /// Buckets classified samples into fixed-size blocks across `interval` — HeartHour's
    /// "every 5 minutes" list for a single hour, or coarser blocks for a longer time-span
    /// selection (§8 of the brief: 44 also accepts a span > 1 hour).
    static func blocks(samples: [HeartSample], interval: DateInterval, blockDuration: TimeInterval, calendar: Calendar = .current) -> [HeartAggregate] {
        guard blockDuration > 0, interval.duration > 0 else { return [] }
        var result: [HeartAggregate] = []
        var start = interval.start
        while start < interval.end {
            let end = min(interval.end, start.addingTimeInterval(blockDuration))
            result.append(aggregate(of: samples.filter { $0.date >= start && $0.date < end }, start: start, end: end))
            start = end
        }
        return result
    }

    /// Picks a sensible block size for HeartHour's list so it always shows roughly 10–12
    /// rows: 5 minutes for a single hour (matching the mockup), scaling up for a longer span.
    static func blockDuration(for interval: DateInterval) -> TimeInterval {
        let targetBlocks = 12.0
        let raw = interval.duration / targetBlocks
        let steps: [TimeInterval] = [300, 600, 900, 1800, 3600, 7200, 10800, 21600, 43200, 86400]
        return steps.first { $0 >= raw } ?? steps.last!
    }

    static func aggregate(of samples: [HeartSample], start: Date, end: Date) -> HeartAggregate {
        guard !samples.isEmpty else { return HeartAggregate(start: start, end: end, min: nil, max: nil, average: nil, count: 0) }
        let values = samples.map(\.bpm)
        let avg = values.reduce(0, +) / Double(values.count)
        return HeartAggregate(start: start, end: end, min: values.min(), max: values.max(), average: avg, count: samples.count)
    }

    /// Aggregate stats over an arbitrary selection of samples (HeartDay/HeartTrend's span
    /// selection header: min/max/average/count over exactly the tapped range).
    static func stats(of samples: [HeartSample]) -> (min: Double, max: Double, average: Double, count: Int)? {
        guard !samples.isEmpty else { return nil }
        let values = samples.map(\.bpm)
        return (values.min()!, values.max()!, values.reduce(0, +) / Double(values.count), samples.count)
    }

    /// Classifies raw heart-rate readings into Asleep/Resting/Walking/Workout/Mindfulness —
    /// precedence order matters where intervals overlap (a workout during a tracked walk
    /// should read as "Workout", not "Walking"; a nap logged as sleep during the day still
    /// reads as "Asleep" even if HealthKit also marked the reading motion-"active").
    /// `motionContextActive` is HKMetadataKeyHeartRateMotionContext (nil when absent).
    static func classify(
        rawSamples: [(date: Date, bpm: Double, source: String, motionContextActive: Bool?)],
        workoutIntervals: [DateInterval],
        sleepIntervals: [DateInterval],
        mindfulIntervals: [DateInterval]
    ) -> [HeartSample] {
        rawSamples.map { raw in
            let context: HeartContext
            if workoutIntervals.contains(where: { $0.contains(raw.date) }) {
                context = .workout
            } else if mindfulIntervals.contains(where: { $0.contains(raw.date) }) {
                context = .mindfulness
            } else if sleepIntervals.contains(where: { $0.contains(raw.date) }) {
                context = .asleep
            } else if raw.motionContextActive == true {
                context = .walking
            } else {
                context = .resting
            }
            return HeartSample(date: raw.date, bpm: raw.bpm, context: context, source: raw.source)
        }
    }

    /// p10–p90 "your normal range" baseline (§5: "leg je keuze uit in het plan" — p10/p90
    /// over the trailing 90 days is wide enough to not flag ordinary day-to-day variation as
    /// out-of-range, while still being tighter than min/max, which one bad night would blow
    /// out permanently). Reuses `ScoringMath.percentile`, the same percentile function the
    /// recovery/strain scoring engine already uses, rather than a second implementation.
    static func normalRange(_ values: [Double]) -> ClosedRange<Double>? {
        let clean = values.filter { $0.isFinite && $0 > 0 }.sorted()
        guard clean.count >= 5 else { return nil }
        let low = ScoringMath.percentile(clean, 0.10)
        let high = ScoringMath.percentile(clean, 0.90)
        guard low <= high else { return nil }
        return low...high
    }

    /// Minutes spent in each heart-rate zone across a set of classified samples, each
    /// reading weighted by the gap to the next reading (so sparser overnight/resting data
    /// doesn't undercount relative to Watch's frequent active-session sampling). Reuses
    /// `OutdoorActivityMetrics.heartRateZone` for the zone thresholds themselves.
    static func zoneMinutes(samples: [HeartSample], maxHeartRate: Double) -> [Int: Double] {
        guard maxHeartRate > 0 else { return [:] }
        let sorted = samples.sorted { $0.date < $1.date }
        var minutesByZone: [Int: Double] = [:]
        for (index, sample) in sorted.enumerated() {
            guard let zone = OutdoorActivityMetrics.heartRateZone(bpm: sample.bpm, maxHeartRate: maxHeartRate) else { continue }
            let gap: TimeInterval
            if index + 1 < sorted.count {
                gap = min(600, sorted[index + 1].date.timeIntervalSince(sample.date))
            } else {
                gap = 60
            }
            minutesByZone[zone, default: 0] += max(0, gap) / 60
        }
        return minutesByZone
    }
}
