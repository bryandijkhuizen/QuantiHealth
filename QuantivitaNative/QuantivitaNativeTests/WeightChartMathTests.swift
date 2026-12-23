import XCTest
@testable import QuantivitaNative

final class WeightChartMathTests: XCTestCase {
    func testThreeMonthChartUsesOneAveragePointPerWeek() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let first = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-08-03T08:00:00Z"))
        let nextWeek = try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: first))
        let points = WeightChartMath.chartPoints(from: [
            WeightSample(date: first, kg: 60),
            WeightSample(date: first.addingTimeInterval(86_400), kg: 62),
            WeightSample(date: nextWeek, kg: 64),
        ], aggregatesByWeek: true, calendar: calendar)

        XCTAssertEqual(points.map(\.kg), [61, 64])
    }

    func testYAxisFocusesOnMeasuredWeightRange() {
        let domain = WeightChartMath.yAxisDomain(for: [
            .init(date: .distantPast, kg: 60),
            .init(date: .distantFuture, kg: 70),
        ])

        XCTAssertEqual(domain.lowerBound, 58.5, accuracy: 0.001)
        XCTAssertEqual(domain.upperBound, 71.5, accuracy: 0.001)
    }

    func testTrendSmoothsDailySwingsOverSevenDays() {
        let start = Date(timeIntervalSince1970: 1_765_000_000)
        let samples = (0..<10).map { WeightSample(date: start.addingTimeInterval(Double($0) * 86_400), kg: $0 % 2 == 0 ? 80 : 81) }
        let trend = WeightChartMath.trend(from: samples, calendar: Calendar(identifier: .gregorian))
        XCTAssertEqual(trend.count, 10)
        XCTAssertEqual(trend.last?.kg ?? 0, 80.571, accuracy: 0.01)
    }

    func testRatePerWeekFollowsSteadyLoss() {
        let start = Date(timeIntervalSince1970: 1_765_000_000)
        let points = (0..<29).map { WeightChartMath.ChartPoint(date: start.addingTimeInterval(Double($0) * 86_400), kg: 82 - Double($0) * 0.02) }
        XCTAssertEqual(WeightChartMath.ratePerWeek(points) ?? 0, -0.14, accuracy: 0.001)
        XCTAssertNil(WeightChartMath.ratePerWeek(Array(points.prefix(3))))
    }

    func testOnlyChangedTypedMeasurementsAreSavedToAppleHealth() {
        var current = HealthSummary()
        current.bodyMassKg = 77.9; current.heightCm = 185; current.bodyFatPercent = 14
        // Unchanged values and empty fields are left alone.
        XCTAssertTrue(HealthKitService.typedMeasurements(bodyMassKg: 77.9, heightCm: 185, bodyFatPercent: nil, current: current).isEmpty)
        XCTAssertTrue(HealthKitService.typedMeasurements(bodyMassKg: 0, heightCm: nil, bodyFatPercent: 0, current: current).isEmpty)
        // A new weight is saved in kilograms; body fat goes to Apple Health as a fraction.
        let changed = HealthKitService.typedMeasurements(bodyMassKg: 79, heightCm: 185, bodyFatPercent: 15, current: current)
        XCTAssertEqual(changed.map(\.0), [.bodyMass, .bodyFatPercentage])
        XCTAssertEqual(changed[0].2, 79, accuracy: 0.001)
        XCTAssertEqual(changed[1].2, 0.15, accuracy: 0.001)
    }
}
