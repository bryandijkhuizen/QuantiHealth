import XCTest
@testable import QuantivitaNative

final class HeartAggregationTests: XCTestCase {
    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }

    private func utcDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    // MARK: - hourlyAggregates

    func testHourlyAggregatesProducesTwentyFourBucketsOnAnOrdinaryDay() {
        let day = utcDate(2026, 6, 15)
        let aggregates = HeartAggregation.hourlyAggregates(samples: [], day: day, calendar: utcCalendar)
        XCTAssertEqual(aggregates.count, 24)
        XCTAssertEqual(aggregates[0].start, day)
    }

    func testHourlyAggregatesBucketsSamplesIntoTheirOwnHour() {
        let day = utcDate(2026, 6, 15)
        let samples = [
            HeartSample(date: utcDate(2026, 6, 15, 3, 10), bpm: 60, context: .resting, source: "Watch"),
            HeartSample(date: utcDate(2026, 6, 15, 3, 40), bpm: 64, context: .resting, source: "Watch"),
            HeartSample(date: utcDate(2026, 6, 15, 9, 5), bpm: 110, context: .walking, source: "Watch"),
        ]
        let aggregates = HeartAggregation.hourlyAggregates(samples: samples, day: day, calendar: utcCalendar)
        XCTAssertEqual(aggregates[3].min, 60)
        XCTAssertEqual(aggregates[3].max, 64)
        XCTAssertEqual(aggregates[3].count, 2)
        XCTAssertEqual(aggregates[9].min, 110)
        XCTAssertEqual(aggregates[9].count, 1)
    }

    /// "No data ≠ 0" — an hour with no samples must report nil, never a literal 0 bpm.
    func testHourlyAggregatesHasNilNotZeroForAnEmptyHour() {
        let day = utcDate(2026, 6, 15)
        let aggregates = HeartAggregation.hourlyAggregates(samples: [], day: day, calendar: utcCalendar)
        for bucket in aggregates {
            XCTAssertNil(bucket.min)
            XCTAssertNil(bucket.max)
            XCTAssertNil(bucket.average)
            XCTAssertFalse(bucket.hasData)
        }
    }

    func testHourlyAggregatesProducesTwentyThreeBucketsOnASpringForwardDay() {
        var amsterdam = Calendar(identifier: .gregorian)
        amsterdam.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        // 2026-03-29: clocks skip from 02:00 to 03:00 CEST in Amsterdam.
        let day = amsterdam.date(from: DateComponents(year: 2026, month: 3, day: 29))!
        let aggregates = HeartAggregation.hourlyAggregates(samples: [], day: day, calendar: amsterdam)
        XCTAssertEqual(aggregates.count, 23)
    }

    func testHourlyAggregatesProducesTwentyFiveBucketsOnAFallBackDay() {
        var amsterdam = Calendar(identifier: .gregorian)
        amsterdam.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        // 2026-10-25: clocks fall back from 03:00 to 02:00 CEST in Amsterdam.
        let day = amsterdam.date(from: DateComponents(year: 2026, month: 10, day: 25))!
        let aggregates = HeartAggregation.hourlyAggregates(samples: [], day: day, calendar: amsterdam)
        XCTAssertEqual(aggregates.count, 25)
    }

    // MARK: - aggregate (single-bucket helper)

    func testAggregateOfEmptySamplesHasNilStatsAndZeroCount() {
        let start = utcDate(2026, 6, 15, 3)
        let end = utcDate(2026, 6, 15, 4)
        let result = HeartAggregation.aggregate(of: [], start: start, end: end)
        XCTAssertNil(result.min)
        XCTAssertEqual(result.count, 0)
        XCTAssertFalse(result.hasData)
    }

    func testAggregateOfSamplesComputesMinMaxAverageAndCount() {
        let start = utcDate(2026, 6, 15, 3)
        let end = utcDate(2026, 6, 15, 4)
        let samples = [
            HeartSample(date: utcDate(2026, 6, 15, 3, 10), bpm: 60, context: .resting, source: "Watch"),
            HeartSample(date: utcDate(2026, 6, 15, 3, 20), bpm: 80, context: .resting, source: "Watch"),
            HeartSample(date: utcDate(2026, 6, 15, 3, 30), bpm: 100, context: .resting, source: "Watch"),
        ]
        let result = HeartAggregation.aggregate(of: samples, start: start, end: end)
        XCTAssertEqual(result.min, 60)
        XCTAssertEqual(result.max, 100)
        XCTAssertEqual(result.average, 80)
        XCTAssertEqual(result.count, 3)
    }

    // MARK: - stats

    func testStatsOfEmptySamplesIsNil() {
        XCTAssertNil(HeartAggregation.stats(of: []))
    }

    func testStatsComputesMinMaxAverageAndCount() {
        let samples = [
            HeartSample(date: utcDate(2026, 1, 1, 0), bpm: 50, context: .asleep, source: "Watch"),
            HeartSample(date: utcDate(2026, 1, 1, 0, 5), bpm: 70, context: .asleep, source: "Watch"),
        ]
        let result = HeartAggregation.stats(of: samples)
        XCTAssertEqual(result?.min, 50)
        XCTAssertEqual(result?.max, 70)
        XCTAssertEqual(result?.average, 60)
        XCTAssertEqual(result?.count, 2)
    }

    // MARK: - blocks / blockDuration

    func testBlockDurationPicksFiveMinutesForASingleHour() {
        let interval = DateInterval(start: utcDate(2026, 1, 1, 3), end: utcDate(2026, 1, 1, 4))
        XCTAssertEqual(HeartAggregation.blockDuration(for: interval), 300)
    }

    func testBlockDurationScalesUpForALongerSpan() {
        let interval = DateInterval(start: utcDate(2026, 1, 1, 0), end: utcDate(2026, 1, 2, 0))
        XCTAssertEqual(HeartAggregation.blockDuration(for: interval), 7200)
    }

    func testBlocksCoverTheWholeIntervalWithoutGapsOrOverlap() {
        let interval = DateInterval(start: utcDate(2026, 1, 1, 3), end: utcDate(2026, 1, 1, 4))
        let blocks = HeartAggregation.blocks(samples: [], interval: interval, blockDuration: 300, calendar: utcCalendar)
        XCTAssertEqual(blocks.count, 12)
        XCTAssertEqual(blocks.first?.start, interval.start)
        XCTAssertEqual(blocks.last?.end, interval.end)
        for (a, b) in zip(blocks, blocks.dropFirst()) {
            XCTAssertEqual(a.end, b.start)
        }
    }

    // MARK: - classify precedence (workout > mindfulness > asleep > walking/resting)

    func testClassifyPrefersWorkoutOverEverythingElse() {
        let date = utcDate(2026, 1, 1, 10)
        let samples = HeartAggregation.classify(
            rawSamples: [(date: date, bpm: 140, source: "Watch", motionContextActive: true)],
            workoutIntervals: [DateInterval(start: utcDate(2026, 1, 1, 9), end: utcDate(2026, 1, 1, 11))],
            sleepIntervals: [DateInterval(start: utcDate(2026, 1, 1, 9), end: utcDate(2026, 1, 1, 11))],
            mindfulIntervals: [DateInterval(start: utcDate(2026, 1, 1, 9), end: utcDate(2026, 1, 1, 11))]
        )
        XCTAssertEqual(samples.first?.context, .workout)
    }

    func testClassifyPrefersMindfulnessOverSleepWhenBothOverlap() {
        let date = utcDate(2026, 1, 1, 10)
        let samples = HeartAggregation.classify(
            rawSamples: [(date: date, bpm: 65, source: "Watch", motionContextActive: nil)],
            workoutIntervals: [],
            sleepIntervals: [DateInterval(start: utcDate(2026, 1, 1, 9), end: utcDate(2026, 1, 1, 11))],
            mindfulIntervals: [DateInterval(start: utcDate(2026, 1, 1, 9), end: utcDate(2026, 1, 1, 11))]
        )
        XCTAssertEqual(samples.first?.context, .mindfulness)
    }

    func testClassifySleepWinsOverMotionContext() {
        let date = utcDate(2026, 1, 1, 10)
        let samples = HeartAggregation.classify(
            rawSamples: [(date: date, bpm: 55, source: "Watch", motionContextActive: true)],
            workoutIntervals: [],
            sleepIntervals: [DateInterval(start: utcDate(2026, 1, 1, 9), end: utcDate(2026, 1, 1, 11))],
            mindfulIntervals: []
        )
        XCTAssertEqual(samples.first?.context, .asleep)
    }

    func testClassifyFallsBackToWalkingOrRestingByMotionContext() {
        let date = utcDate(2026, 1, 1, 10)
        let walking = HeartAggregation.classify(
            rawSamples: [(date: date, bpm: 95, source: "Watch", motionContextActive: true)],
            workoutIntervals: [], sleepIntervals: [], mindfulIntervals: []
        )
        let resting = HeartAggregation.classify(
            rawSamples: [(date: date, bpm: 62, source: "Watch", motionContextActive: false)],
            workoutIntervals: [], sleepIntervals: [], mindfulIntervals: []
        )
        let unknown = HeartAggregation.classify(
            rawSamples: [(date: date, bpm: 62, source: "Watch", motionContextActive: nil)],
            workoutIntervals: [], sleepIntervals: [], mindfulIntervals: []
        )
        XCTAssertEqual(walking.first?.context, .walking)
        XCTAssertEqual(resting.first?.context, .resting)
        XCTAssertEqual(unknown.first?.context, .resting)
    }

    // MARK: - normalRange (baseline)

    func testNormalRangeIsNilBelowFiveCleanValues() {
        XCTAssertNil(HeartAggregation.normalRange([50, 55, 60, 65]))
    }

    func testNormalRangeComputesP10ToP90OfCleanValues() {
        let values = (1...100).map(Double.init) // 1...100
        let range = HeartAggregation.normalRange(values)
        XCTAssertNotNil(range)
        if let range {
            XCTAssertEqual(range.lowerBound, 10.9, accuracy: 0.5)
            XCTAssertEqual(range.upperBound, 90.1, accuracy: 0.5)
        }
    }

    func testNormalRangeIgnoresNonPositiveAndNonFiniteValues() {
        let values: [Double] = [0, -5, .nan, .infinity, 40, 45, 50, 55, 60]
        XCTAssertNotNil(HeartAggregation.normalRange(values))
    }

    // MARK: - zoneMinutes

    func testZoneMinutesIsEmptyWhenMaxHeartRateIsNotPositive() {
        let samples = [HeartSample(date: utcDate(2026, 1, 1), bpm: 150, context: .workout, source: "Watch")]
        XCTAssertTrue(HeartAggregation.zoneMinutes(samples: samples, maxHeartRate: 0).isEmpty)
    }

    func testZoneMinutesWeightsEachSampleByItsGapToTheNextCappedAtTenMinutes() {
        let maxHR = 200.0
        let samples = [
            // 75% of max -> zone 3.
            HeartSample(date: utcDate(2026, 1, 1, 0, 0), bpm: 150, context: .workout, source: "Watch"),
            // Gap to next reading is 20 minutes, capped at 10.
            HeartSample(date: utcDate(2026, 1, 1, 0, 20), bpm: 150, context: .workout, source: "Watch"),
        ]
        let zones = HeartAggregation.zoneMinutes(samples: samples, maxHeartRate: maxHR)
        // First sample: capped 10 min gap. Last sample: fixed 60s fallback = 1 min.
        XCTAssertEqual(zones[3] ?? 0, 11, accuracy: 0.01)
    }

    func testZoneMinutesSkipsReadingsBelowZoneOneThreshold() {
        let maxHR = 200.0
        // 40% of max — below the 50% floor for zone 1.
        let samples = [HeartSample(date: utcDate(2026, 1, 1), bpm: 80, context: .resting, source: "Watch")]
        XCTAssertTrue(HeartAggregation.zoneMinutes(samples: samples, maxHeartRate: maxHR).isEmpty)
    }

    // MARK: - HeartFilterState.matches

    private var sample: HeartSample {
        HeartSample(date: utcDate(2026, 1, 5, 14), bpm: 90, context: .walking, source: "Apple Watch")
    }

    func testDefaultFilterMatchesAnySample() {
        XCTAssertTrue(HeartFilterState.default.matches(sample, calendar: utcCalendar))
    }

    func testFilterRejectsSamplesOutsideTheSituationSet() {
        var filter = HeartFilterState.default
        filter.situations = [.resting]
        XCTAssertFalse(filter.matches(sample, calendar: utcCalendar))
    }

    func testFilterRejectsSamplesOutsideTheBpmRange() {
        var filter = HeartFilterState.default
        filter.minBpm = 100
        filter.maxBpm = 180
        XCTAssertFalse(filter.matches(sample, calendar: utcCalendar))
    }

    func testFilterRejectsExcludedSources() {
        var filter = HeartFilterState.default
        filter.excludedSources = ["Apple Watch"]
        XCTAssertFalse(filter.matches(sample, calendar: utcCalendar))
    }

    func testFilterExcludesWorkoutsFromAveragesWhenEnabled() {
        var filter = HeartFilterState.default
        filter.excludeWorkoutsFromAverages = true
        let workoutSample = HeartSample(date: utcDate(2026, 1, 5, 14), bpm: 140, context: .workout, source: "Apple Watch")
        XCTAssertFalse(filter.matches(workoutSample, calendar: utcCalendar))
    }

    func testFilterRejectsSamplesOutsideTheTimeOfDaySet() {
        var filter = HeartFilterState.default
        filter.timesOfDay = [.night] // sample is at 14:00, afternoon.
        XCTAssertFalse(filter.matches(sample, calendar: utcCalendar))
    }

    func testFilterTrainingDaysUsesTheInjectedPredicate() {
        var filter = HeartFilterState.default
        filter.days = .trainingDays
        XCTAssertFalse(filter.matches(sample, calendar: utcCalendar, isTrainingDay: { _ in false }))
        XCTAssertTrue(filter.matches(sample, calendar: utcCalendar, isTrainingDay: { _ in true }))
    }

    func testFilterCombinesEveryDimension() {
        // Sample must fail if ANY one dimension disagrees, even when the rest match.
        var filter = HeartFilterState.default
        filter.situations = [.walking]
        filter.timesOfDay = [.afternoon]
        filter.minBpm = 70
        filter.maxBpm = 120
        XCTAssertTrue(filter.matches(sample, calendar: utcCalendar))
        filter.maxBpm = 80 // now bpm 90 falls outside the range.
        XCTAssertFalse(filter.matches(sample, calendar: utcCalendar))
    }

    func testRemoveClearsOnlyThatFilterDimension() {
        var filter = HeartFilterState.default
        filter.minBpm = 100
        filter.maxBpm = 150
        filter.days = .weekdays
        filter.remove("bpm")
        XCTAssertEqual(filter.minBpm, HeartFilterState.default.minBpm)
        XCTAssertEqual(filter.maxBpm, HeartFilterState.default.maxBpm)
        XCTAssertEqual(filter.days, .weekdays) // untouched.
    }

    func testIsDefaultReflectsWhetherAnyDimensionWasChanged() {
        XCTAssertTrue(HeartFilterState.default.isDefault)
        var filter = HeartFilterState.default
        filter.days = .weekend
        XCTAssertFalse(filter.isDefault)
    }
}
