import XCTest
@testable import QuantivitaNative

/// Covers the tightened "strong match" rule (docs/design/resume/PROMPT.md point 4 & point 1's
/// root cause): same type, same source/device, short gap, neither already merged or on
/// Strava — this is the one rule the suggestion banner, its row and the "N split runs to
/// merge" counter all share, so loosening it anywhere is what let unrelated real workouts get
/// flagged as a "split run" with no way to remove them.
@MainActor
final class SplitRunCandidateTests: XCTestCase {
    private let base = ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z")!

    private func workout(id: String, startOffsetMinutes: Double, durationMinutes: Double = 30, typeCode: Int = 1, sourceBundleIdentifier: String? = "com.apple.health", merge: WorkoutMerge? = nil) -> Workout {
        var workout = Workout(
            id: id, title: "Run \(id)", startTime: base.addingTimeInterval(startOffsetMinutes * 60),
            durationMinutes: durationMinutes, energyKcal: 200, typeCode: typeCode,
            sourceName: "Apple Watch", sourceBundleIdentifier: sourceBundleIdentifier
        )
        workout.merge = merge
        return workout
    }

    func testStrongMatchSameTypeSameSourceShortGap() {
        let a = workout(id: "a", startOffsetMinutes: 0, durationMinutes: 30)
        let b = workout(id: "b", startOffsetMinutes: 40, durationMinutes: 30) // 10 min gap
        let result = SplitRunCandidate.detect(in: [a, b])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.first.id, "a")
        XCTAssertEqual(result.first?.second.id, "b")
    }

    func testDifferentDeviceIsNotAMatchEvenWithAShortGap() {
        let a = workout(id: "a", startOffsetMinutes: 0, durationMinutes: 30, sourceBundleIdentifier: "com.apple.health")
        let b = workout(id: "b", startOffsetMinutes: 40, durationMinutes: 30, sourceBundleIdentifier: "com.strava.strava")
        XCTAssertTrue(SplitRunCandidate.detect(in: [a, b]).isEmpty)
    }

    func testDifferentTypeIsNotAMatch() {
        let a = workout(id: "a", startOffsetMinutes: 0, durationMinutes: 30, typeCode: 1)
        let b = workout(id: "b", startOffsetMinutes: 40, durationMinutes: 30, typeCode: 3)
        XCTAssertTrue(SplitRunCandidate.detect(in: [a, b]).isEmpty)
    }

    func testGapOverFifteenMinutesIsNotAMatch() {
        let a = workout(id: "a", startOffsetMinutes: 0, durationMinutes: 30)
        let b = workout(id: "b", startOffsetMinutes: 30 + 16, durationMinutes: 30)
        XCTAssertTrue(SplitRunCandidate.detect(in: [a, b]).isEmpty)
    }

    func testAlreadyMergedWorkoutIsNotAMatch() {
        let existingMerge = WorkoutMerge(id: "merge-1", sourceWorkoutIds: ["x", "y"], strategy: "concatenate", createdAt: "2026-11-01T10:00:00Z", createdBy: "user", sources: [], warnings: [])
        let a = workout(id: "a", startOffsetMinutes: 0, durationMinutes: 30, merge: existingMerge)
        let b = workout(id: "b", startOffsetMinutes: 40, durationMinutes: 30)
        XCTAssertTrue(SplitRunCandidate.detect(in: [a, b]).isEmpty)
    }

    func testAlreadyOnStravaIsNotAMatch() {
        let a = workout(id: "a", startOffsetMinutes: 0, durationMinutes: 30)
        let b = workout(id: "b", startOffsetMinutes: 40, durationMinutes: 30)
        let queue = [StravaQueueItem(id: "a", title: "Run a", startTime: "2026-12-01T10:00:00Z", state: "ready")]
        XCTAssertTrue(SplitRunCandidate.detect(in: [a, b], stravaQueue: queue).isEmpty)
    }

    func testFailedStravaUploadDoesNotExcludeAStrongMatch() {
        let a = workout(id: "a", startOffsetMinutes: 0, durationMinutes: 30)
        let b = workout(id: "b", startOffsetMinutes: 40, durationMinutes: 30)
        let queue = [StravaQueueItem(id: "a", title: "Run a", startTime: "2026-12-01T10:00:00Z", state: "failed")]
        XCTAssertEqual(SplitRunCandidate.detect(in: [a, b], stravaQueue: queue).count, 1)
    }

    func testUnsortedInputIsHandledByStartTime() {
        let a = workout(id: "a", startOffsetMinutes: 0, durationMinutes: 30)
        let b = workout(id: "b", startOffsetMinutes: 40, durationMinutes: 30)
        let result = SplitRunCandidate.detect(in: [b, a])
        XCTAssertEqual(result.first?.first.id, "a")
        XCTAssertEqual(result.first?.second.id, "b")
    }
}
