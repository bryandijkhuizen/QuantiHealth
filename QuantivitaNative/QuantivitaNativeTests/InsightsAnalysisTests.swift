import XCTest
@testable import QuantivitaNative

/// Insights phases 2–4: linked workout series, training load, sleep nights, performance
/// bests and the period report. Synthetic data only.
final class InsightsAnalysisTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        calendar.firstWeekday = 2
        return calendar
    }()
    private lazy var now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 12))!

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func split(_ meters: Double, _ seconds: Double) -> WorkoutTelemetry.Split {
        WorkoutTelemetry.Split(distanceMeters: meters, durationSeconds: seconds)
    }

    // MARK: - Linked workout series

    func testDownsampleCapsPointsAndKeepsOrder() {
        let points = (0..<1000).reversed().map { WorkoutSeriesPoint(minute: Double($0) / 10, value: Double($0)) }
        let result = WorkoutSeriesMath.downsample(points, maximum: 240)
        XCTAssertLessThanOrEqual(result.count, 240)
        XCTAssertEqual(result, result.sorted { $0.minute < $1.minute })
    }

    func testSplitRangesAreCumulativeMinutes() {
        let ranges = WorkoutSeriesMath.splitRanges([split(1000, 300), split(1000, 360)])
        XCTAssertEqual(ranges[0], 0...5)
        XCTAssertEqual(ranges[1], 5...11)
    }

    func testValueAtMinuteNeedsANearbySample() {
        let points = [WorkoutSeriesPoint(minute: 1, value: 140), WorkoutSeriesPoint(minute: 2, value: 150)]
        XCTAssertEqual(WorkoutSeriesMath.value(at: 1.9, in: points), 150)
        XCTAssertNil(WorkoutSeriesMath.value(at: 10, in: points))
        XCTAssertEqual(WorkoutSeriesMath.average(points, in: 0...3), 145)
    }

    func testStravaPowerStreamBuildsPowerSeries() {
        var ride = Workout(id: "ride", title: "Ride", startTime: now, durationMinutes: 60, energyKcal: 600, typeCode: 3)
        ride.stravaEnrichment = StravaEnrichment(status: "ok", streams: .init(time: .init(data: [0, 60, 120]), watts: .init(data: [180, 200, 220])))
        let series = WorkoutSeriesMath.build(workout: ride, isCycling: true)
        XCTAssertEqual(series.power.map(\.value), [180, 200, 220])
        XCTAssertEqual(series.power.last?.minute, 2)
        XCTAssertEqual(series.durationMinutes, 60)
    }

    func testStravaRideWithoutEnrichmentStillNeedsIt() {
        var ride = Workout(id: "vitaride", title: "Cycling", startTime: now, durationMinutes: 36, energyKcal: 301, typeCode: 3)
        ride.sourceBundleIdentifier = StravaEnrichmentService.stravaBundleIdentifier
        XCTAssertTrue(StravaEnrichmentService.needsEnrichment(ride))
        ride.stravaEnrichment = StravaEnrichment(status: "matched", computed: .init(isVirtual: true, hasPowerMeter: true), deviceNameVersion: 1)
        XCTAssertFalse(StravaEnrichmentService.needsEnrichment(ride))
        var watch = Workout(id: "watch", title: "Cycling", startTime: now, durationMinutes: 36, energyKcal: 301, typeCode: 3)
        watch.sourceBundleIdentifier = "com.apple.health"
        XCTAssertFalse(StravaEnrichmentService.needsEnrichment(watch))
    }

    func testRideElevationFallsBackToStrava() {
        var ride = Workout(id: "vitaride", title: "Cycling", startTime: now, durationMinutes: 36, energyKcal: 301, typeCode: 3)
        XCTAssertEqual(ride.effectiveElevationGainMeters, 0)
        var detail = StravaEnrichment.Detail()
        detail.totalElevationGainMeters = 168
        ride.stravaEnrichment = StravaEnrichment(status: "matched", detail: detail)
        XCTAssertEqual(ride.effectiveElevationGainMeters, 168)
        ride.elevationGainMeters = 120
        XCTAssertEqual(ride.effectiveElevationGainMeters, 120)
    }

    func testUnnamedVirtualRideIsFetchedAgainForItsDeviceName() {
        var ride = Workout(id: "vitaride", title: "Cycling", startTime: now, durationMinutes: 36, energyKcal: 301, typeCode: 3)
        ride.sourceBundleIdentifier = StravaEnrichmentService.stravaBundleIdentifier
        ride.stravaEnrichment = StravaEnrichment(status: "matched", detail: .init(), computed: .init(isVirtual: true))
        XCTAssertTrue(StravaEnrichmentService.needsEnrichment(ride))
        ride.stravaEnrichment?.deviceNameVersion = 1
        XCTAssertFalse(StravaEnrichmentService.needsEnrichment(ride))
        ride.stravaEnrichment?.deviceNameVersion = nil
        ride.stravaEnrichment?.detail?.deviceName = "Zwift"
        XCTAssertFalse(StravaEnrichmentService.needsEnrichment(ride))
    }

    func testYogaAndPilatesAreMobilitySessions() {
        let yoga = Workout(id: "yoga", title: "Yoga", startTime: now, durationMinutes: 10, energyKcal: 50, typeCode: 7)
        let pilates = Workout(id: "pilates", title: "Pilates", startTime: now, durationMinutes: 30, energyKcal: 120, typeCode: 12)
        let strength = Workout(id: "strength", title: "Strength training", startTime: now, durationMinutes: 45, energyKcal: 300, typeCode: 5)
        XCTAssertTrue(yoga.isMobilitySession)
        XCTAssertTrue(pilates.isMobilitySession)
        XCTAssertFalse(strength.isMobilitySession)
    }

    // MARK: - Training load

    func testSteadyLoadSettlesFitnessAndFatigue() {
        let loads = (0..<300).map { (date: now.addingTimeInterval(Double($0) * 86_400), load: 100.0) }
        let points = TrainingLoadMath.series(loads)
        XCTAssertEqual(points.last!.fitness, 100, accuracy: 1)
        XCTAssertEqual(points.last!.fatigue, 100, accuracy: 0.01)
        XCTAssertEqual(points.last!.form, 0, accuracy: 1)
    }

    func testHeavyWeekRaisesFatigueAboveFitness() {
        let loads = (0..<60).map { (date: now.addingTimeInterval(Double($0) * 86_400), load: $0 >= 53 ? 120.0 : 50.0) }
        let points = TrainingLoadMath.series(loads)
        XCTAssertLessThan(points.last!.form, -10)
        let ratio = TrainingLoadMath.acuteChronicRatio(points)!
        XCTAssertGreaterThan(ratio, 1.5)
        XCTAssertEqual(TrainingLoadStatus.from(ratio: ratio), .wellAbove)
        XCTAssertEqual(TrainingLoadStatus.from(ratio: 1.0), .steady)
        XCTAssertEqual(FormZone.from(form: 8), .fresh)
    }

    func testDailyLoadsHaveOneEntryPerDayAndZeroOnRestDays() {
        let run = Workout(id: "run", title: "Run", startTime: calendar.date(byAdding: .day, value: -2, to: now)!, durationMinutes: 45, energyKcal: 450, averageHeartRate: 150, maxHeartRate: 185, typeCode: 1)
        let loads = TrainingLoadMath.dailyLoads(workouts: [run], days: 7, endingOn: now, restingHeartRate: 55, calendar: calendar)
        XCTAssertEqual(loads.count, 7)
        XCTAssertEqual(loads.filter { $0.load > 0 }.count, 1)
        XCTAssertTrue(calendar.isDate(loads.first { $0.load > 0 }!.date, inSameDayAs: run.startTime))
    }

    // MARK: - Sleep

    func testNightGroupsStagesAndCountsOverlapOnce() {
        let intervals = [
            SleepInterval(stage: .core, start: date(18, 23), end: date(19, 3)),
            SleepInterval(stage: .core, start: date(18, 23), end: date(19, 1)), // second source, same stretch
            SleepInterval(stage: .awake, start: date(19, 3), end: date(19, 3, 20)),
            SleepInterval(stage: .deep, start: date(19, 3, 20), end: date(19, 7)),
            SleepInterval(stage: .core, start: date(18, 15), end: date(18, 15, 30)) // afternoon nap, the day before
        ]
        let nights = SleepMath.nights(from: intervals, calendar: calendar)
        let night = nights.first { calendar.isDate($0.date, inSameDayAs: date(19, 0)) }!
        XCTAssertEqual(night.asleepMinutes, 460, accuracy: 0.01)
        XCTAssertEqual(night.awakeMinutes, 20, accuracy: 0.01)
        XCTAssertEqual(night.deepMinutes, 220, accuracy: 0.01)
        XCTAssertEqual(night.bedtime, date(18, 23))
        XCTAssertEqual(night.clockHours(night.bedtime, calendar: calendar), -1, accuracy: 0.001)
        XCTAssertEqual(nights.count, 2)
    }

    func testBedtimeSpreadNeedsThreeNights() {
        func night(_ day: Int, bedHour: Int) -> SleepNight {
            let morning = calendar.startOfDay(for: date(day, 0))
            return SleepNight(date: morning, bedtime: date(day - 1, bedHour), wake: date(day, 7), asleepMinutes: 420, remMinutes: 0, coreMinutes: 0, deepMinutes: 0, awakeMinutes: 0, segments: [])
        }
        XCTAssertNil(SleepMath.bedtimeSpreadMinutes([night(18, bedHour: 23), night(19, bedHour: 23)], calendar: calendar))
        XCTAssertEqual(SleepMath.bedtimeSpreadMinutes([night(17, bedHour: 23), night(18, bedHour: 23), night(19, bedHour: 23)], calendar: calendar)!, 0, accuracy: 0.001)
        XCTAssertEqual(SleepMath.formatClock(hours: -0.5), "23:30")
    }

    // MARK: - Performance

    func testFastestSplitWindowSkipsPartialSplits() {
        let splits = [split(1000, 300), split(1000, 290), split(1000, 280), split(1000, 310), split(400, 100)]
        XCTAssertEqual(PerformanceMath.fastestSplitWindow(splits, kilometers: 2), 570)
        XCTAssertNil(PerformanceMath.fastestSplitWindow(splits, kilometers: 5))
    }

    func testPaceBestsFallBackToWholeRunAverage() {
        let run = Workout(id: "run", title: "Run", startTime: now, durationMinutes: 50, energyKcal: 500, distanceMeters: 10_000, typeCode: 1)
        let bests = PerformanceMath.paceBests([run])
        let tenK = bests.first { $0.kilometers == 10 }!
        XCTAssertEqual(tenK.seconds, 3000, accuracy: 0.01)
        XCTAssertTrue(tenK.isEstimate)
        XCTAssertNil(bests.first { $0.kilometers == 21 })
    }

    func testPowerCurveTakesBestRidePerWindow() {
        func ride(_ id: String, _ fiveMinutes: Double) -> Workout {
            var workout = Workout(id: id, title: "Ride", startTime: now, durationMinutes: 60, energyKcal: 600, typeCode: 3)
            workout.stravaEnrichment = StravaEnrichment(status: "ok", computed: .init(bestPowerWatts: ["300": fiveMinutes, "3600": nil]))
            return workout
        }
        let curve = PerformanceMath.powerCurve([ride("a", 250), ride("b", 280)])
        XCTAssertEqual(curve.map(\.seconds), [300])
        XCTAssertEqual(curve.first?.watts, 280)
    }

    func testEfficiencyTrendRisesWhenSpeedPerBeatImproves() {
        let runs = (0..<5).map { index in
            Workout(id: "r\(index)", title: "Run", startTime: calendar.date(byAdding: .day, value: index * 7, to: now)!,
                    durationMinutes: 50, energyKcal: 500, distanceMeters: 10_000 + Double(index) * 200, averageHeartRate: 150, typeCode: 1)
        }
        let points = PerformanceMath.efficiency(runs, rides: false)
        XCTAssertEqual(points.count, 5)
        XCTAssertEqual(points[0].value, 200.0 / 150, accuracy: 0.0001)
        XCTAssertGreaterThan(PerformanceMath.trendPercent(points)!, 5)
    }

    // MARK: - Period report

    func testWeekReportComparesWithWeekBefore() {
        let thisWeek = PeriodReportMath.interval(.week, offset: 0, now: now, calendar: calendar)
        let lastWeek = PeriodReportMath.interval(.week, offset: -1, now: now, calendar: calendar)
        XCTAssertEqual(lastWeek.end, thisWeek.start)
        let workouts = [
            Workout(id: "a", title: "Run", startTime: thisWeek.start.addingTimeInterval(3600 * 30), durationMinutes: 40, energyKcal: 400, distanceMeters: 8000, typeCode: 1),
            Workout(id: "b", title: "Run", startTime: thisWeek.start.addingTimeInterval(3600 * 54), durationMinutes: 30, energyKcal: 300, distanceMeters: 6000, typeCode: 1)
        ]
        var history = BaselineHistory()
        history.restingHeartRate = [BiomarkerSample(date: thisWeek.start.addingTimeInterval(3600 * 8), value: 52), BiomarkerSample(date: lastWeek.start.addingTimeInterval(3600 * 8), value: 56)]
        let current = PeriodReportMath.summary(thisWeek, workouts: workouts, scores: [], history: history, weights: [], calendar: calendar)
        let previous = PeriodReportMath.summary(lastWeek, workouts: workouts, scores: [], history: history, weights: [], calendar: calendar)
        XCTAssertEqual(current.workoutCount, 2)
        XCTAssertEqual(current.distanceKm, 14, accuracy: 0.001)
        XCTAssertEqual(previous.workoutCount, 0)
        let rows = PeriodReportMath.rows(current, previous: previous)
        XCTAssertEqual(rows.first { $0.title == "Avg resting HR" }?.isImprovement, true)
        XCTAssertEqual(rows.first { $0.title == "Workouts" }?.change, "+2")
        XCTAssertEqual(PeriodReportMath.formatMinutes(70), "1h 10m")
    }

    // MARK: - Metric detail

    func testMetricPeriodStatsAndCatalog() {
        let samples = [BiomarkerSample(date: now, value: 8000), BiomarkerSample(date: now.addingTimeInterval(86_400), value: 12_000)]
        let stats = MetricPeriodStats.make(samples)!
        XCTAssertEqual(stats.average, 10_000)
        XCTAssertEqual(stats.minimum, 8000)
        XCTAssertEqual(stats.days, 2)
        XCTAssertNil(MetricPeriodStats.make([]))
        XCTAssertTrue(HealthMetric.steps.isDailyTotal)
        XCTAssertFalse(HealthMetric.respiratoryRate.isDailyTotal)
        XCTAssertEqual(HealthMetric.wristTemperature.fractionDigits, 1)
    }

    func testTotalEnergySumsActiveAndRestingPerDay() {
        let day = calendar.startOfDay(for: now)
        let active = [BiomarkerSample(date: day, value: 800)]
        let resting = [BiomarkerSample(date: day.addingTimeInterval(3600), value: 1900), BiomarkerSample(date: day.addingTimeInterval(-86_400), value: 1850)]
        let total = HealthMetric.summedByDay(active, resting, calendar: calendar)
        XCTAssertEqual(total.map(\.value), [1850, 2700])
        XCTAssertEqual(HealthMetric.distance.unit, "km")
    }
}
