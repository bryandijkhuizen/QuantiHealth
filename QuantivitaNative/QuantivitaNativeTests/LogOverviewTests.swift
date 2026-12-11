import XCTest
@testable import QuantivitaNative

final class LogOverviewTests: XCTestCase {
    private func workout(
        id: String, source: String = "healthkit", title: String = "Workout", start: Date,
        durationMinutes: Double = 30, typeCode: Int = 1, hasRoute: Bool = false,
        telemetry: WorkoutTelemetry? = nil, sourceName: String? = nil, progressaDetails: ProgressaDetails? = nil
    ) -> Workout {
        var workout = Workout(
            id: id, source: source, title: title, startTime: start,
            durationMinutes: durationMinutes, energyKcal: 200, typeCode: typeCode,
            hasRoute: hasRoute, sourceName: sourceName, progressaDetails: progressaDetails
        )
        workout.telemetry = telemetry
        return workout
    }

    // MARK: - LogFilter

    func testLogFilterMatchesStrength() {
        let progressaLinked = workout(id: "1", start: .now, typeCode: 5, progressaDetails: ProgressaDetails(exerciseCount: 1, totalSets: 1, totalVolumeKg: 100, hasVolumeData: true, exercises: []))
        let progressaApp = workout(id: "2", source: "progressa", start: .now, typeCode: 0)
        let run = workout(id: "3", start: .now, typeCode: 1)
        XCTAssertTrue(LogFilter.strength.matches(progressaLinked))
        XCTAssertTrue(LogFilter.strength.matches(progressaApp))
        XCTAssertFalse(LogFilter.strength.matches(run))
    }

    func testLogFilterMatchesRunIncludesHiking() {
        let run = workout(id: "1", start: .now, typeCode: 1)
        let hike = workout(id: "2", start: .now, typeCode: 8)
        let walk = workout(id: "3", start: .now, typeCode: 2)
        XCTAssertTrue(LogFilter.run.matches(run))
        XCTAssertTrue(LogFilter.run.matches(hike))
        XCTAssertFalse(LogFilter.run.matches(walk))
    }

    func testLogFilterMatchesWalkAndRide() {
        XCTAssertTrue(LogFilter.walk.matches(workout(id: "1", start: .now, typeCode: 2)))
        XCTAssertTrue(LogFilter.ride.matches(workout(id: "2", start: .now, typeCode: 3)))
        XCTAssertFalse(LogFilter.walk.matches(workout(id: "3", start: .now, typeCode: 3)))
    }

    func testLogFilterMatchesOtherExcludesEverythingElse() {
        let swim = workout(id: "1", start: .now, typeCode: 4)
        let run = workout(id: "2", start: .now, typeCode: 1)
        XCTAssertTrue(LogFilter.other.matches(swim))
        XCTAssertFalse(LogFilter.other.matches(run))
    }

    func testLogFilterAllAlwaysMatches() {
        XCTAssertTrue(LogFilter.all.matches(workout(id: "1", start: .now, typeCode: 99)))
    }

    // MARK: - dedupeLikelyDuplicates

    func testDedupeCollapsesSameTypeCloseStartCloseDuration() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let watch = workout(id: "watch", start: start, durationMinutes: 30, typeCode: 1, sourceName: "Apple Watch")
        let strava = workout(id: "strava", start: start.addingTimeInterval(20), durationMinutes: 31, typeCode: 1, sourceName: "Strava")
        let result = LogOverview.dedupeLikelyDuplicates([watch, strava])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].duplicateSources?.count, 2)
    }

    func testDedupeKeepsTheRicherEntry() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let plain = workout(id: "plain", start: start, durationMinutes: 30, typeCode: 1, hasRoute: false, sourceName: "Strava")
        let withRoute = workout(id: "withRoute", start: start.addingTimeInterval(10), durationMinutes: 30, typeCode: 1, hasRoute: true, sourceName: "Apple Watch")
        let result = LogOverview.dedupeLikelyDuplicates([plain, withRoute])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].id, "withRoute")
    }

    func testDedupeDoesNotCollapseDifferentTypes() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let run = workout(id: "run", start: start, typeCode: 1)
        let ride = workout(id: "ride", start: start, typeCode: 3)
        let result = LogOverview.dedupeLikelyDuplicates([run, ride])
        XCTAssertEqual(result.count, 2)
    }

    func testDedupeDoesNotCollapseFarApartStartTimes() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let first = workout(id: "first", start: start, typeCode: 1)
        let second = workout(id: "second", start: start.addingTimeInterval(600), typeCode: 1)
        let result = LogOverview.dedupeLikelyDuplicates([first, second])
        XCTAssertEqual(result.count, 2)
    }

    func testDedupeNeverCollapsesProgressaWorkouts() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let details = ProgressaDetails(exerciseCount: 1, totalSets: 1, totalVolumeKg: 100, hasVolumeData: true, exercises: [])
        let first = workout(id: "first", start: start, durationMinutes: 30, typeCode: 5, progressaDetails: details)
        let second = workout(id: "second", start: start.addingTimeInterval(10), durationMinutes: 30, typeCode: 5, progressaDetails: details)
        let result = LogOverview.dedupeLikelyDuplicates([first, second])
        XCTAssertEqual(result.count, 2)
    }

    // MARK: - groupByWeek

    func testGroupByWeekGroupsByMondayStartWeekMostRecentFirst() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let thisMonday = ISO8601DateFormatter().date(from: "2026-12-07T09:00:00Z")!
        let thisWednesday = ISO8601DateFormatter().date(from: "2026-12-09T09:00:00Z")!
        let lastSunday = ISO8601DateFormatter().date(from: "2026-12-06T09:00:00Z")!

        let a = workout(id: "a", start: thisMonday, durationMinutes: 30, typeCode: 1)
        let b = workout(id: "b", start: thisWednesday, durationMinutes: 20, typeCode: 1)
        let c = workout(id: "c", start: lastSunday, durationMinutes: 10, typeCode: 1)

        let groups = LogOverview.groupByWeek([a, b, c], calendar: calendar)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].workouts.map(\.id), ["b", "a"])
        XCTAssertEqual(groups[1].workouts.map(\.id), ["c"])
    }

    func testGroupByWeekComputesTotals() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let a = workout(id: "a", start: start, durationMinutes: 30, typeCode: 1)
        var b = workout(id: "b", start: start.addingTimeInterval(3600), durationMinutes: 20, typeCode: 1)
        b.distanceMeters = 5000
        let group = LogOverview.groupByWeek([a, b])[0]
        XCTAssertEqual(group.totalDurationMinutes, 50, accuracy: 0.01)
        XCTAssertEqual(group.totalDistanceMeters, 5000, accuracy: 0.01)
    }
}
