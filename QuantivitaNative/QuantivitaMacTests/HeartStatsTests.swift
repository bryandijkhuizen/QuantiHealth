import XCTest

final class HeartStatsTests: XCTestCase {
    private let today = DayMath.day(2026, 12, 25)

    func testAveragesComparePeriodsAndAGapOpensTheLine() {
        var days = (0..<20).map { HeartDay(day: today - $0, restingBpm: 50, hrvMs: nil) }
        days.removeAll { (5...9).contains(today - $0.day) }
        days += (30..<50).map { HeartDay(day: today - $0, restingBpm: 54, hrvMs: 60) }
        let p = Period(key: .days30, start: today - 29, end: today, previousStart: today - 59, previousEnd: today - 30, previousLabel: "previous 30 days", unit: .week)
        let series = HeartStats.series(days, period: p)
        let resting = series[0]
        XCTAssertEqual(resting.average, 50)
        XCTAssertEqual(resting.previousAverage, 54)
        XCTAssertEqual(Set(resting.points.map(\.run)), [0, 1])
        XCTAssertEqual(HeartStats.change(resting, previousLabel: p.previousLabel).text, "4 bpm lower than previous 30 days")
        // HRV was only measured before the period: still listed, with its latest value and no points.
        XCTAssertEqual(series[1].latest?.value, 60)
        XCTAssertTrue(series[1].points.isEmpty)
        XCTAssertNil(series[1].average)
    }

    func testSampleIsTheSameEveryTime() {
        XCTAssertEqual(HeartStats.sample(today: today), HeartStats.sample(today: today))
        XCTAssertGreaterThan(HeartStats.sample(today: today).count, 300)
    }
}
