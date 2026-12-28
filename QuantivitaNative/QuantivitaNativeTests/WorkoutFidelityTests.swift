import CoreLocation
import XCTest
@testable import QuantivitaNative

final class WorkoutFidelityTests: XCTestCase {
    func testOnlyExactHealthKitUUIDsAreSelectedAsSources() {
        let valid = UUID()
        let workouts = [
            workout(id: valid.uuidString),
            workout(id: "not-a-uuid"),
            workout(id: UUID().uuidString, source: "progressa"),
        ]

        XCTAssertEqual(WorkoutFidelity.sourceUUIDs(for: workouts), [valid])
    }

    func testHeartRateAverageIsWeightedByWorkoutDuration() {
        let short = workout(id: UUID().uuidString, duration: 10, averageHeartRate: 100)
        let long = workout(id: UUID().uuidString, duration: 30, averageHeartRate: 140)

        XCTAssertEqual(WorkoutFidelity.weightedAverageHeartRate(for: [short, long]), 130, accuracy: 0.001)
    }

    func testLocationsAreSortedAndExactDuplicatesRemoved() {
        let start = Date(timeIntervalSince1970: 1_000)
        let first = location(latitude: 52, longitude: 4, altitude: 10, date: start)
        let duplicate = location(latitude: 52, longitude: 4, altitude: 99, date: start)
        let second = location(latitude: 52.1, longitude: 4.1, altitude: 15, date: start.addingTimeInterval(1))

        let result = WorkoutFidelity.deduplicatedLocations([second, duplicate, first])

        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.map(\.timestamp), [start, start.addingTimeInterval(1)])
    }

    func testElevationGainIgnoresDescent() {
        let start = Date(timeIntervalSince1970: 1_000)
        let locations = [10.0, 16.0, 13.0, 20.0].enumerated().map {
            location(latitude: 52, longitude: 4 + Double($0.offset) / 100, altitude: $0.element, date: start.addingTimeInterval(Double($0.offset)))
        }
        XCTAssertEqual(WorkoutFidelity.elevationGain(locations), 13, accuracy: 0.001)
    }

    func testElevationGainUsesRecordedAscentOnlyWithoutRoute() {
        let start = Date(timeIntervalSince1970: 1_000)
        let locations = [10.0, 16.0].enumerated().map {
            location(latitude: 52, longitude: 4 + Double($0.offset) / 100, altitude: $0.element, date: start.addingTimeInterval(Double($0.offset)))
        }
        XCTAssertEqual(WorkoutFidelity.elevationGain([], recordedAscent: 84), 84, accuracy: 0.001)
        XCTAssertEqual(WorkoutFidelity.elevationGain(locations, recordedAscent: 84), 6, accuracy: 0.001)
        XCTAssertEqual(WorkoutFidelity.elevationGain([], recordedAscent: nil), 0, accuracy: 0.001)
        XCTAssertEqual(WorkoutFidelity.elevationGain([], recordedAscent: -3), 0, accuracy: 0.001)
    }

    func testMovingDurationCountsActiveTimeNotMultiDaySpan() {
        let day1 = Date(timeIntervalSince1970: 1_000_000)
        let day3 = day1.addingTimeInterval(2 * 86_400) // two days later
        let walk = timedWorkout(start: day1, minutes: 57)
        let run = timedWorkout(start: day3, minutes: 32)

        // The wall-clock span is ~48h; the active time is only 89 minutes.
        XCTAssertEqual(WorkoutFidelity.movingDuration(for: [run, walk]), 89 * 60, accuracy: 0.001)
    }

    func testOverlappingWorkoutsCountSharedTimeOnce() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let first = timedWorkout(start: start, minutes: 60)
        let overlapping = timedWorkout(start: start.addingTimeInterval(30 * 60), minutes: 60)

        XCTAssertEqual(WorkoutFidelity.activeSegments(for: [first, overlapping]).count, 1)
        XCTAssertEqual(WorkoutFidelity.movingDuration(for: [first, overlapping]), 90 * 60, accuracy: 0.001)
    }

    func testPausedGapsCoverTheIdleTimeBetweenWorkouts() throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let first = timedWorkout(start: start, minutes: 30)
        let second = timedWorkout(start: start.addingTimeInterval(90 * 60), minutes: 30)

        let gaps = WorkoutFidelity.pausedGaps(for: [first, second])
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(try XCTUnwrap(gaps.first).duration, 60 * 60, accuracy: 0.001) // the hour between them
    }

    private func timedWorkout(start: Date, minutes: Double) -> Workout {
        Workout(id: UUID().uuidString, title: "Workout", startTime: start, durationMinutes: minutes, energyKcal: 0)
    }

    private func workout(
        id: String, source: String = "healthkit", duration: Double = 30,
        averageHeartRate: Double = 0
    ) -> Workout {
        Workout(
            id: id, source: source, title: "Workout", startTime: .now,
            durationMinutes: duration, energyKcal: 0, averageHeartRate: averageHeartRate
        )
    }

    private func location(latitude: Double, longitude: Double, altitude: Double, date: Date) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            altitude: altitude, horizontalAccuracy: 1, verticalAccuracy: 1,
            timestamp: date
        )
    }
}

extension WorkoutFidelityTests {
    func testRoutePointsAreThinnedAndKeepBothEnds() {
        let start = Date(timeIntervalSince1970: 1_000)
        let locations = (0..<10).map {
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: 52.123456789, longitude: 4 + Double($0) / 1000), altitude: 3.26,
                       horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: start.addingTimeInterval(Double($0) * 10))
        }
        let all = WorkoutFidelity.routePoints(locations, start: start)
        XCTAssertEqual(all.count, 10)
        XCTAssertEqual(all[1], [52.12346, 4.001, 3.3, 10])
        let thin = WorkoutFidelity.routePoints(locations, start: start, limit: 4)
        XCTAssertEqual(thin.map { $0[3] }, [0, 30, 60, 90])
        XCTAssertEqual(WorkoutFidelity.routePoints([locations[0]], start: start), [])
    }
}

final class LiveWorkoutReportTests: XCTestCase {
    func testOnlyMeasuredValuesGoAlong() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var report = LiveWorkoutReport(id: "w1", sport: LiveWorkoutReport.sport(for: .running), state: .running, startedAt: start, elapsedSeconds: 61.4,
                                       heartRate: 141.6, distanceMeters: 0, speedMetersPerSecond: 2.957)
        var body = report.body
        XCTAssertEqual(body["sport"] as? String, "running")
        XCTAssertEqual(body["state"] as? String, "running")
        XCTAssertEqual(body["elapsedSeconds"] as? Double, 61)
        XCTAssertEqual(body["heartRate"] as? Double, 142)
        XCTAssertEqual(body["speedMetersPerSecond"] as? Double, 2.96)
        // Nothing measured yet is left out, not sent as zero.
        XCTAssertNil(body["distanceMeters"])
        XCTAssertNil(body["powerWatts"])
        XCTAssertNil(body["position"])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(body))

        report.position = CLLocationCoordinate2D(latitude: 52.123456789, longitude: 4.987654321)
        report.state = .ended
        body = report.body
        XCTAssertEqual(body["position"] as? [Double], [52.12346, 4.98765])
        XCTAssertEqual(body["state"] as? String, "ended")
        XCTAssertEqual(LiveWorkoutReport.sport(for: .traditionalStrengthTraining), "strength")
        XCTAssertEqual(LiveWorkoutReport.sport(for: .yoga), "other")
    }

    func testWatchPositionSurvivesTheTrip() {
        let position = WatchLivePosition(latitude: 52.1, longitude: 5.2)
        XCTAssertEqual(position.encoded.flatMap(WatchLivePosition.decode), position)
        XCTAssertNil(WatchLivePosition.decode(Data("nonsense".utf8)))
    }
}

final class BodyMeasurementsTests: XCTestCase {
    func testRowsShowTheLatestValueAndTheChangeOverThePeriod() throws {
        let json = """
        {"entries":[
          {"date":"2026-10-01","type":"waist","value":86,"unit":"cm","source":"progressa"},
          {"date":"2026-11-20","type":"waist","value":84,"unit":"cm","source":"progressa"},
          {"date":"2026-12-10","type":"waist","value":83.2,"unit":"cm","source":"progressa"},
          {"date":"2026-12-10","type":"body_fat","value":14.5,"unit":"%","source":"progressa"},
          {"date":"2026-12-10","type":"weight","value":79.2,"unit":"kg","source":"apple_health"}
        ],"count":5,"latest":{}}
        """
        let rows = try JSONDecoder().decode(BodyMeasurements.self, from: Data(json.utf8)).rows(since: "2026-11-01")
        XCTAssertEqual(rows.map(\.type), ["body_fat", "waist"])
        XCTAssertNil(rows[0].change)
        XCTAssertEqual(rows[1].value, 83.2)
        XCTAssertEqual(rows[1].change ?? 0, -0.8, accuracy: 0.001)
    }
}
