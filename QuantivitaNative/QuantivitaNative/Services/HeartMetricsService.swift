import HealthKit
import Foundation

/// HealthKit access for the Heart details feature (HeartHome/Day/Hour/Trend) — hour/day/
/// week/month aggregates via `HKStatisticsCollectionQuery` (new to this codebase; every
/// existing HealthKitService query is either a cumulative sum, a single latest sample, or a
/// full raw-sample fetch) plus classified raw per-day samples for the Day/Hour screens.
/// Deliberately its own service rather than folded into HealthKitService, same reasoning as
/// MindKitService: a materially different query shape, reusing the broad read grant
/// `HealthKitService.requestAuthorization()` already obtains at onboarding (extended for
/// Heart's few extra types — walking/cardio-recovery/high-low/irregular-rhythm), so no
/// separate authorization step is needed here.
final class HeartMetricsService {
    static let shared = HeartMetricsService()

    private let store = HKHealthStore()
    private let bpmUnit = HKUnit.count().unitDivided(by: .minute())

    /// Raw per-day heart-rate samples, keyed by local start-of-day — fetched once per day
    /// and reused by every period/filter that needs that day (§9's caching requirement).
    /// Invalidated for "today" by `invalidateToday()`, called from an HKObserverQuery.
    private var dayCache: [Date: [HKQuantitySample]] = [:]

    // MARK: - Raw per-day samples + classification (HeartDay, HeartHour)

    /// Classified heart-rate samples covering `interval`, built from the per-day raw-sample
    /// cache (a multi-day span unions each day's cached samples rather than issuing one big
    /// query, so the common case — reopening a day already viewed — stays free).
    func classifiedSamples(in interval: DateInterval, workouts: [Workout], calendar: Calendar = .current) async -> [HeartSample] {
        var raw: [HKQuantitySample] = []
        var day = calendar.startOfDay(for: interval.start)
        let lastDay = calendar.startOfDay(for: interval.end)
        while day <= lastDay {
            raw.append(contentsOf: await rawHeartRateSamples(forDayStarting: day, calendar: calendar))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        let inRange = raw.filter { $0.startDate >= interval.start && $0.startDate < interval.end }
        guard !inRange.isEmpty else { return [] }
        let workoutIntervals = workouts.map { DateInterval(start: $0.startTime, duration: max(60, $0.effectiveDurationMinutes * 60)) }
        async let sleep = asleepIntervals(start: interval.start, end: interval.end)
        async let mindful = mindfulIntervals(start: interval.start, end: interval.end)
        let (sleepIntervals, mindfulIntervals) = await (sleep, mindful)
        let rawTuples = inRange.map { sample -> (date: Date, bpm: Double, source: String, motionContextActive: Bool?) in
            (
                date: sample.startDate,
                bpm: sample.quantity.doubleValue(for: bpmUnit),
                source: sample.sourceRevision.source.name,
                motionContextActive: motionContextActive(sample)
            )
        }
        return HeartAggregation.classify(
            rawSamples: rawTuples, workoutIntervals: workoutIntervals,
            sleepIntervals: sleepIntervals, mindfulIntervals: mindfulIntervals
        )
    }

    /// Today's stress (StressScorer) from awake, still heart rate and awake HRV readings.
    /// `hrvReadings` are raw SDNN samples (AppModel.hrvHistory); readings during sleep or a
    /// workout are left out, the same way those heart-rate samples are.
    func todayStress(workouts: [Workout], hrvReadings: [BiomarkerSample], restingHeartRate: Double?, now: Date = .now, calendar: Calendar = .current) async -> StressResult? {
        let start = calendar.startOfDay(for: now)
        let interval = DateInterval(start: start, end: max(start, now))
        async let heart = classifiedSamples(in: interval, workouts: workouts, calendar: calendar)
        async let sleep = asleepIntervals(start: calendar.date(byAdding: .hour, value: -12, to: start) ?? start, end: interval.end)
        let (samples, sleepIntervals) = await (heart, sleep)
        let workoutIntervals = workouts.map { DateInterval(start: $0.startTime, duration: max(60, $0.effectiveDurationMinutes * 60)) }
        let today = hrvReadings.filter { $0.date >= interval.start && $0.date <= interval.end }
        return StressScorer.calculate(
            heart: samples, hrv: today, restingHeartRate: restingHeartRate,
            hrvBaseline: StressScorer.hrvBaseline(hrvReadings, before: now, calendar: calendar),
            excluded: sleepIntervals + workoutIntervals
        )
    }

    private func motionContextActive(_ sample: HKQuantitySample) -> Bool? {
        guard let value = sample.metadata?[HKMetadataKeyHeartRateMotionContext] as? NSNumber else { return nil }
        return HKHeartRateMotionContext(rawValue: value.intValue) == .active
    }

    private func rawHeartRateSamples(forDayStarting dayStart: Date, calendar: Calendar) async -> [HKQuantitySample] {
        if let cached = dayCache[dayStart] { return cached }
        guard let type = HKObjectType.quantityType(forIdentifier: .heartRate) else { return [] }
        let end = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
        let samples: [HKQuantitySample] = await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: dayStart, end: end)
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKQuantitySample]) ?? [])
            }
            store.execute(query)
        }
        dayCache[dayStart] = samples
        return samples
    }

    private func asleepIntervals(start: Date, end: Date) async -> [DateInterval] {
        guard let type = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        let samples: [HKCategorySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: start, end: end), limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKCategorySample]) ?? [])
            }
            store.execute(query)
        }
        let asleepValues: Set<Int> = [
            HKCategoryValueSleepAnalysis.asleepREM.rawValue, HKCategoryValueSleepAnalysis.asleepCore.rawValue,
            HKCategoryValueSleepAnalysis.asleepDeep.rawValue, HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
        ]
        return samples.filter { asleepValues.contains($0.value) }.map { DateInterval(start: $0.startDate, end: max($0.startDate, $0.endDate)) }
    }

    /// Mindfulness read access is granted lazily by MindKitService on first Mind session
    /// start (docs/design/mind/PROMPT.md §7), not by HealthKitService's broad onboarding
    /// grant — until a user has started one, this simply returns no intervals rather than
    /// failing, so the Mindfulness filter/context just shows no data instead of erroring.
    private func mindfulIntervals(start: Date, end: Date) async -> [DateInterval] {
        guard let type = HKObjectType.categoryType(forIdentifier: .mindfulSession) else { return [] }
        let samples: [HKCategorySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: start, end: end), limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKCategorySample]) ?? [])
            }
            store.execute(query)
        }
        return samples.map { DateInterval(start: $0.startDate, end: max($0.startDate, $0.endDate)) }
    }

    // MARK: - Hour/day/week/month aggregates (HeartTrend's W/M/6M/Y bars, HeartHome's tiles)

    /// Min/max/average per bucket over `[start, end)`, via `HKStatisticsCollectionQuery` —
    /// the only query shape here that never loads raw samples, so a 6-month or 1-year range
    /// stays cheap. `identifier` lets this serve heart rate (min/max bars), resting HR, HRV,
    /// walking HR, cardio recovery and VO₂ max alike (§9 lists all of them as
    /// HKStatisticsCollectionQuery candidates).
    func aggregates(identifier: HKQuantityTypeIdentifier, unit: HKUnit, start: Date, end: Date, bucket: DateComponents, calendar: Calendar = .current) async -> [HeartAggregate] {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return [] }
        let anchor = calendar.startOfDay(for: start)
        return await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
            let query = HKStatisticsCollectionQuery(
                quantityType: type, quantitySamplePredicate: predicate,
                options: [.discreteMin, .discreteMax, .discreteAverage], anchorDate: anchor, intervalComponents: bucket
            )
            query.initialResultsHandler = { _, collection, _ in
                var result: [HeartAggregate] = []
                collection?.enumerateStatistics(from: start, to: end) { stats, _ in
                    result.append(HeartAggregate(
                        start: stats.startDate, end: stats.endDate,
                        min: stats.minimumQuantity()?.doubleValue(for: unit),
                        max: stats.maximumQuantity()?.doubleValue(for: unit),
                        average: stats.averageQuantity()?.doubleValue(for: unit)
                    ))
                }
                continuation.resume(returning: result)
            }
            store.execute(query)
        }
    }

    /// Daily-averaged history for the non-heart-rate biomarkers (resting HR, HRV, walking
    /// HR, cardio recovery, VO₂ max) over `since...now` — one bucket per day regardless of
    /// the requested trend period; HeartTrend itself re-groups into weeks/months for 6M/Y
    /// the same way `Array<BiomarkerSample>.dailyAveraged()` already does for the existing
    /// Trends screen sparklines.
    func dailyHistory(_ metric: HeartMetric, since: Date) async -> [BiomarkerSample] {
        let (identifier, unit): (HKQuantityTypeIdentifier, HKUnit)
        switch metric {
        case .restingHeartRate: (identifier, unit) = (.restingHeartRate, bpmUnit)
        case .hrv: (identifier, unit) = (.heartRateVariabilitySDNN, .secondUnit(with: .milli))
        case .walking: (identifier, unit) = (.walkingHeartRateAverage, bpmUnit)
        case .cardioRecovery: (identifier, unit) = (.heartRateRecoveryOneMinute, bpmUnit)
        case .vo2Max: (identifier, unit) = (.vo2Max, HKUnit(from: "ml/kg*min"))
        case .heartRate, .sleepingAverage: return []
        }
        var bucket = DateComponents(); bucket.day = 1
        let aggregates = await aggregates(identifier: identifier, unit: unit, start: since, end: .now, bucket: bucket)
        return aggregates.compactMap { agg in agg.average.map { BiomarkerSample(date: agg.start, value: $0) } }
    }

    // MARK: - Heart notifications (30-day high/low/irregular-rhythm events)

    func heartEvents(since: Date) async -> [HeartEvent] {
        async let high = categoryEvents(.highHeartRateEvent, kind: .high, since: since)
        async let low = categoryEvents(.lowHeartRateEvent, kind: .low, since: since)
        async let irregular = categoryEvents(.irregularHeartRhythmEvent, kind: .irregularRhythm, since: since)
        return await (high + low + irregular).sorted { $0.date > $1.date }
    }

    private func categoryEvents(_ identifier: HKCategoryTypeIdentifier, kind: HeartEvent.Kind, since: Date) async -> [HeartEvent] {
        guard let type = HKObjectType.categoryType(forIdentifier: identifier) else { return [] }
        let samples: [HKCategorySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: since, end: nil), limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKCategorySample]) ?? [])
            }
            store.execute(query)
        }
        return samples.map { HeartEvent(date: $0.startDate, kind: kind) }
    }

    // MARK: - Live updates

    /// Same observer shape as `HealthKitService.observeWorkoutsInBackground` — a new heart-rate
    /// sample drops today's cached raw samples so the next read re-fetches it instead of
    /// serving stale data for the rest of the day.
    @discardableResult
    func observeHeartRateChanges(onChange: @escaping () -> Void) -> HKObserverQuery? {
        guard let type = HKObjectType.quantityType(forIdentifier: .heartRate) else { return nil }
        let query = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, completionHandler, _ in
            self?.dayCache[Calendar.current.startOfDay(for: .now)] = nil
            onChange()
            completionHandler()
        }
        store.execute(query)
        return query
    }

    func stopObserving(_ query: HKObserverQuery) {
        store.stop(query)
    }
}

struct HeartEvent: Hashable, Identifiable {
    enum Kind: String { case high, low, irregularRhythm

        var label: String {
            switch self {
            case .high: return "High heart rate"
            case .low: return "Low heart rate"
            case .irregularRhythm: return "Irregular rhythm"
            }
        }
    }

    let date: Date
    let kind: Kind
    var id: Date { date }
}
