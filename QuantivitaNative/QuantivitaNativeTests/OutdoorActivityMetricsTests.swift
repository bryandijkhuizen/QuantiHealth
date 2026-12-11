import XCTest
@testable import QuantivitaNative

final class OutdoorActivityMetricsTests: XCTestCase {
    func testFormatPaceMatchesSpecExample() {
        // 7 min 19 s per km.
        XCTAssertEqual(OutdoorActivityMetrics.formatPace(secondsPerKm: 439), "7:19 /km")
    }

    func testFormatPaceRoundsSecondsAndPadsBelowTen() {
        XCTAssertEqual(OutdoorActivityMetrics.formatPace(secondsPerKm: 305.6), "5:06 /km")
    }

    func testFormatPaceIsDashForNonPositiveOrNonFiniteInput() {
        XCTAssertEqual(OutdoorActivityMetrics.formatPace(secondsPerKm: 0), "—")
        XCTAssertEqual(OutdoorActivityMetrics.formatPace(secondsPerKm: -10), "—")
        XCTAssertEqual(OutdoorActivityMetrics.formatPace(secondsPerKm: .infinity), "—")
        XCTAssertEqual(OutdoorActivityMetrics.formatPace(secondsPerKm: .nan), "—")
    }

    func testPaceSecondsPerKmFromDistanceAndDuration() {
        // 5 km in 25 minutes = 5:00 /km.
        XCTAssertEqual(OutdoorActivityMetrics.paceSecondsPerKm(distanceMeters: 5000, durationSeconds: 1500), 300)
        XCTAssertNil(OutdoorActivityMetrics.paceSecondsPerKm(distanceMeters: 0, durationSeconds: 1500))
        XCTAssertNil(OutdoorActivityMetrics.paceSecondsPerKm(distanceMeters: 5000, durationSeconds: 0))
    }

    func testFormatSpeedMatchesSpecExample() {
        XCTAssertEqual(OutdoorActivityMetrics.formatSpeedKmh(29.3), "29.3 km/h")
    }

    func testFormatSpeedIsDashForNonPositiveOrNonFiniteInput() {
        XCTAssertEqual(OutdoorActivityMetrics.formatSpeedKmh(0), "—")
        XCTAssertEqual(OutdoorActivityMetrics.formatSpeedKmh(-5), "—")
        XCTAssertEqual(OutdoorActivityMetrics.formatSpeedKmh(.nan), "—")
    }

    func testSpeedKmhFromDistanceAndDuration() {
        // 30 km in 1 hour = 30 km/h.
        XCTAssertEqual(OutdoorActivityMetrics.speedKmh(distanceMeters: 30000, durationSeconds: 3600), 30)
    }

    func testGroupSplitsMergesEveryNAndDropsTrailingPartialGroup() {
        let splits = (1...12).map { WorkoutTelemetry.Split(distanceMeters: 1000, durationSeconds: Double($0) * 300) }
        let grouped = OutdoorActivityMetrics.groupSplits(splits, every: 5)
        XCTAssertEqual(grouped.count, 2) // 12 splits / 5 = 2 full groups, 2 left over dropped
        XCTAssertEqual(grouped[0].distanceMeters, 5000)
        XCTAssertEqual(grouped[0].durationSeconds, (1...5).reduce(0) { $0 + Double($1) * 300 })
    }

    func testGroupSplitsOfOneReturnsInputUnchanged() {
        let splits = [WorkoutTelemetry.Split(distanceMeters: 1000, durationSeconds: 300)]
        XCTAssertEqual(OutdoorActivityMetrics.groupSplits(splits, every: 1), splits)
    }

    func testHeartRateZoneMinutesBucketsByFractionOfMax() {
        let maxHR = 200.0
        let samples = [
            // 55% of max -> Z1, 2 minutes.
            WorkoutTelemetry.HeartRate(time: "2026-01-01T00:00:00Z", bpm: 110, endTime: "2026-01-01T00:02:00Z"),
            // 95% of max -> Z5, 1 minute.
            WorkoutTelemetry.HeartRate(time: "2026-01-01T00:02:00Z", bpm: 190, endTime: "2026-01-01T00:03:00Z"),
            // 40% of max -> below Z1, not counted at all.
            WorkoutTelemetry.HeartRate(time: "2026-01-01T00:03:00Z", bpm: 80, endTime: "2026-01-01T00:05:00Z"),
        ]
        let zones = OutdoorActivityMetrics.heartRateZoneMinutes(samples: samples, maxHeartRate: maxHR)
        XCTAssertEqual(zones[1] ?? 0, 2, accuracy: 0.001)
        XCTAssertEqual(zones[5] ?? 0, 1, accuracy: 0.001)
        XCTAssertNil(zones[2])
        XCTAssertNil(zones[3])
        XCTAssertNil(zones[4])
        XCTAssertEqual(zones.values.reduce(0, +), 3, accuracy: 0.001)
    }

    func testHeartRateZoneMinutesIsEmptyWithoutAMaxHeartRate() {
        let samples = [WorkoutTelemetry.HeartRate(time: "2026-01-01T00:00:00Z", bpm: 150, endTime: "2026-01-01T00:01:00Z")]
        XCTAssertTrue(OutdoorActivityMetrics.heartRateZoneMinutes(samples: samples, maxHeartRate: 0).isEmpty)
    }
}
