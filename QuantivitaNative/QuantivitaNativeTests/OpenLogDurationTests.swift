import XCTest
@testable import QuantivitaNative

/// A log that's still open has no duration yet; the cards must not show the sets-based
/// estimate for it (25 sets and 10 exercises read as "102 min" mid-workout).
final class OpenLogDurationTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-27T11:12:00Z")!

    private func log(startedMinutesAgo minutes: Double, durationMinutes: Double = 0) -> Workout {
        var workout = Workout(
            id: "progressa:1", title: "Workout", startTime: now.addingTimeInterval(-minutes * 60),
            durationMinutes: durationMinutes, energyKcal: 0, distanceMeters: 0, typeCode: 5, sourceName: "Progressa"
        )
        workout.source = "progressa"
        workout.progressaDetails = ProgressaDetails(exerciseCount: 10, totalSets: 25, totalVolumeKg: 1000, hasVolumeData: true, exercises: [])
        return workout
    }

    func testOpenLogShowsDashInsteadOfEstimate() {
        let open = log(startedMinutesAgo: 52)
        XCTAssertTrue(open.isStillBeingLogged(now: now))
        XCTAssertEqual(open.shownDurationMinutes(now: now), "–")
    }

    func testFinishedLogShowsItsDuration() {
        let finished = log(startedMinutesAgo: 70, durationMinutes: 59)
        XCTAssertFalse(finished.isStillBeingLogged(now: now))
        XCTAssertEqual(finished.shownDurationMinutes(now: now), "59")
    }

    func testOldLogWithoutEndTimeKeepsEstimate() {
        let old = log(startedMinutesAgo: 60 * 24)
        XCTAssertFalse(old.isStillBeingLogged(now: now))
        XCTAssertEqual(old.shownDurationMinutes(now: now), "102")
    }

    func testWeekTotalLeavesOutTheEstimateOfAnOpenLog() {
        var open = log(startedMinutesAgo: 52)
        open.startTime = Date().addingTimeInterval(-52 * 60)
        var finished = log(startedMinutesAgo: 70, durationMinutes: 59)
        finished.startTime = Date().addingTimeInterval(-26 * 3600)
        let week = LogOverview.WeekGroup(id: "week", weekStart: now, workouts: [open, finished])
        XCTAssertEqual(week.totalDurationMinutes, 59, accuracy: 0.01)
    }
}
