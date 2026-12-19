import XCTest
@testable import QuantivitaNative

final class BaselineEngineTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        return calendar
    }()
    private lazy var today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 9))!

    private func series(days: Int, value: (Int) -> Double) -> [BiomarkerSample] {
        (1...days).map { offset in
            BiomarkerSample(date: calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: today))!, value: value(offset))
        }.sorted { $0.date < $1.date }
    }

    func testEmptyHistoryGivesNoBaselineAndCalibratingStatus() {
        XCTAssertNil(BaselineEngine.baseline([], before: today, calendar: calendar))
        XCTAssertNil(BaselineEngine.normalRange([], before: today, calendar: calendar))
        XCTAssertEqual(BaselineEngine.status(of: 50, range: nil, daysCollected: 0), .calibrating(daysCollected: 0, daysNeeded: 42))
        XCTAssertEqual(BaselineEngine.status(of: nil, range: nil, daysCollected: 0), .noData)
    }

    func testWindowExcludesTodayAndDaysOlderThanSixty() {
        var samples = series(days: 80) { _ in 50 }
        samples.append(BiomarkerSample(date: calendar.startOfDay(for: today), value: 999))
        let values = BaselineEngine.window(samples, before: today, calendar: calendar)
        XCTAssertEqual(values.count, 60)
        XCTAssertFalse(values.contains(999))
    }

    func testStatusUsesNormalRangeOnceEnoughDays() {
        let samples = series(days: 60) { 50 + Double($0 % 5) - 2 }
        let range = BaselineEngine.normalRange(samples, before: today, calendar: calendar)!
        XCTAssertEqual(range.center, 50, accuracy: 0.01)
        XCTAssertEqual(BaselineEngine.status(of: 50, range: range, daysCollected: 60), .withinNormal)
        XCTAssertEqual(BaselineEngine.status(of: 70, range: range, daysCollected: 60), .above)
        XCTAssertEqual(BaselineEngine.status(of: 30, range: range, daysCollected: 60), .below)
        XCTAssertEqual(BaselineEngine.status(of: 70, range: range, daysCollected: 10), .calibrating(daysCollected: 10, daysNeeded: 42))
    }

    func testIdenticalReadingsStillGiveANonZeroBand() {
        let samples = series(days: 30) { _ in 55 }
        let range = BaselineEngine.normalRange(samples, before: today, calendar: calendar)!
        XCTAssertLessThan(range.lower, 55)
        XCTAssertGreaterThan(range.upper, 55)
    }

    func testRollingAverageNeedsThreeReadingsInSevenDays() {
        let sparse = [
            BiomarkerSample(date: calendar.date(byAdding: .day, value: -6, to: today)!, value: 40),
            BiomarkerSample(date: calendar.date(byAdding: .day, value: -1, to: today)!, value: 60),
        ]
        XCTAssertTrue(BaselineEngine.rollingAverage(sparse, calendar: calendar).isEmpty)
        let dense = series(days: 7) { Double($0) }
        let rolling = BaselineEngine.rollingAverage(dense, calendar: calendar)
        XCTAssertEqual(rolling.last?.value ?? 0, 4, accuracy: 0.001)
    }

    func testRealBaselineNowMovesRecoveryWithHRVAndRestingHeartRate() {
        let history = BaselineHistory(
            hrv: series(days: 60) { 60 + Double($0 % 7) - 3 },
            restingHeartRate: series(days: 60) { 55 + Double($0 % 3) - 1 },
            sleepMinutes: series(days: 60) { _ in 450 }
        )
        var good = HealthSummary()
        good.hrvMs = 72; good.restingHeartBpm = 52; good.sleepMinutes = 450
        var poor = good
        poor.hrvMs = 42; poor.restingHeartBpm = 63
        let goodScore = DailyScoringEngine.calculate(summary: good, workouts: [], history: history, day: today, calendar: calendar).recovery.score
        let poorScore = DailyScoringEngine.calculate(summary: poor, workouts: [], history: history, day: today, calendar: calendar).recovery.score
        XCTAssertGreaterThan(goodScore, poorScore + 20)
    }

    func testBodyBatteryLeavesStressOutWhenNotMeasured() {
        let battery = DailyScoringEngine.bodyBattery(recovery: 80, sleep: 85, strain: 50, stress: nil, activeEnergy: 360, steps: 6000)
        XCTAssertFalse(battery.factors.contains { $0.label.contains("tress") })
        let withStress = DailyScoringEngine.bodyBattery(recovery: 80, sleep: 85, strain: 50, stress: 14, activeEnergy: 360, steps: 6000)
        XCTAssertTrue(withStress.factors.contains { $0.label == "Stress drain" })
    }

    func testSignificantChangeIgnoresNoiseWithinNormalVariation() {
        let samples = series(days: 60) { 50 + Double($0 % 5) - 2 }
        let range = BaselineEngine.normalRange(samples, before: today, calendar: calendar)
        XCTAssertNil(BaselineEngine.significantChange(current: [50, 51, 49, 50], previous: [50, 50, 51, 49], range: range))
        XCTAssertNotNil(BaselineEngine.significantChange(current: [58, 59, 60, 58], previous: [50, 50, 51, 49], range: range))
    }

    func testScoreHistoryLeavesUnmeasuredDaysEmpty() {
        let history = BaselineHistory(hrv: series(days: 10) { _ in 60 }, restingHeartRate: series(days: 10) { _ in 55 })
        let points = ScoreHistory.build(days: 14, endingOn: today, history: history, workouts: [], calendar: calendar)
        XCTAssertEqual(points.count, 14)
        XCTAssertNil(points.last?.recovery) // today has no reading in the series
        XCTAssertNotNil(points[points.count - 2].recovery)
    }
}
