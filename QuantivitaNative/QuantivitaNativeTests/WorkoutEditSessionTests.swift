import XCTest
@testable import QuantivitaNative

/// WorkoutEditSession's local behavior. The PATCH behind save() is covered by the server's
/// shared-db.test.js.
@MainActor
final class WorkoutEditSessionTests: XCTestCase {
    private func makeSession() -> WorkoutEditSession {
        WorkoutEditSession(workoutId: "w1", title: "Push day", startTime: Date(timeIntervalSince1970: 0), endTime: Date(timeIntervalSince1970: 3600))
    }

    func testNotDirtyRightAfterLoad() {
        XCTAssertFalse(makeSession().isDirty)
    }

    /// A merged HealthKit+Progressa workout keeps its HealthKit `id` — only
    /// `externalWorkoutId` carries the Progressa `workouts` row id every training-write
    /// endpoint is keyed by. Edit must act on that id, not the HealthKit one, or every
    /// request 404s (the edit screen stuck loading, or dismissing right back out).
    func testProgressaWorkoutIdPrefersExternalWorkoutIdOverTheHealthKitId() {
        let merged = Workout(
            id: "healthkit-uuid-123", externalWorkoutId: "progressa-row-456",
            title: "Push day", startTime: Date(), durationMinutes: 60, energyKcal: 300,
            progressaDetails: ProgressaDetails(exerciseCount: 1, totalSets: 1, totalVolumeKg: 80, hasVolumeData: true, exercises: [])
        )
        XCTAssertEqual(WorkoutEditSession.progressaWorkoutId(for: merged), "progressa-row-456")
    }

    /// A workout with no Progressa link has no `externalWorkoutId` to fall back to — Edit
    /// isn't offered for these (RDWorkoutDetailScreen gates the button on `progressaDetails`
    /// being non-nil), but the fallback still shouldn't crash if ever called.
    func testProgressaWorkoutIdFallsBackToTheWorkoutsOwnIdWhenThereIsNoExternalId() {
        let unlinked = Workout(id: "healthkit-uuid-789", title: "Run", startTime: Date(), durationMinutes: 30, energyKcal: 200)
        XCTAssertEqual(WorkoutEditSession.progressaWorkoutId(for: unlinked), "healthkit-uuid-789")
    }

    func testRenamingMarksDirty() {
        let session = makeSession()
        session.title = "Pull day"
        XCTAssertTrue(session.isDirty)
    }

    func testEditingATimeMarksDirty() {
        let session = makeSession()
        session.startTime = session.startTime.addingTimeInterval(60)
        XCTAssertTrue(session.isDirty)
    }
}
