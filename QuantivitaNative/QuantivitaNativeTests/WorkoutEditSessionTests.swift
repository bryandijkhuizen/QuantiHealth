import XCTest
@testable import QuantivitaNative

/// Pure local-mutation behavior of WorkoutEditSession (dec11 handoff part 2, item 5) — no
/// network, so no AppModel round trip. save()'s diff-application against the backend is
/// exercised by the Node-side shared-db.test.js tests for the same endpoints it calls
/// (updateProgressaWorkout, deleteProgressaExerciseBlock, reorderProgressaExerciseBlocks,
/// replaceProgressaExercise) plus a real device/simulator run, not a Swift unit test.
@MainActor
final class WorkoutEditSessionTests: XCTestCase {
    private func makeSession(
        title: String = "Push day",
        exercises: [WorkoutEditSession.EditableExercise] = [
            WorkoutEditSession.EditableExercise(id: "b1", exerciseId: "e1", exerciseName: "Bench Press", sets: [
                WorkoutEditSession.EditableSet(id: "s1", weightKg: 80, reps: 10, rir: 2, isWarmup: false),
                WorkoutEditSession.EditableSet(id: "s2", weightKg: 80, reps: 8, rir: 1, isWarmup: false),
            ]),
        ]
    ) -> WorkoutEditSession {
        WorkoutEditSession(workoutId: "w1", title: title, startTime: Date(timeIntervalSince1970: 0), endTime: Date(timeIntervalSince1970: 3600), exercises: exercises)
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

    func testEditingASetFieldMarksDirty() {
        let session = makeSession()
        session.setWeight("b1", setId: "s1", value: 82.5)
        XCTAssertTrue(session.isDirty)
        XCTAssertEqual(session.exercises[0].sets[0].weightKg, 82.5)
    }

    func testTogglingWarmupMarksDirtyAndFlips() {
        let session = makeSession()
        XCTAssertFalse(session.exercises[0].sets[0].isWarmup)
        session.toggleWarmup("b1", setId: "s1")
        XCTAssertTrue(session.exercises[0].sets[0].isWarmup)
        XCTAssertTrue(session.isDirty)
    }

    func testAddSetAppendsANewSetCopyingTheLastOnesNumbers() {
        let session = makeSession()
        session.addSet(to: "b1")
        XCTAssertEqual(session.exercises[0].sets.count, 3)
        let added = session.exercises[0].sets[2]
        XCTAssertTrue(added.id.hasPrefix("new-"))
        XCTAssertEqual(added.weightKg, 80)
        XCTAssertEqual(added.reps, 8)
        XCTAssertTrue(session.isDirty)
    }

    func testRemoveSetDropsItAndStaysDirty() {
        let session = makeSession()
        session.removeSet("b1", setId: "s2")
        XCTAssertEqual(session.exercises[0].sets.map(\.id), ["s1"])
        XCTAssertTrue(session.isDirty)
    }

    func testAddExerciseAppendsWithOneEmptySet() {
        let session = makeSession()
        session.addExercise(TrainingExerciseOption(id: "e2", name: "Shoulder Press", isBuiltin: true, primaryMuscleName: "Shoulders", weightType: "external"))
        XCTAssertEqual(session.exercises.count, 2)
        XCTAssertEqual(session.exercises[1].exerciseName, "Shoulder Press")
        XCTAssertEqual(session.exercises[1].sets.count, 1)
        XCTAssertTrue(session.exercises[1].id.hasPrefix("new-"))
    }

    func testRemoveExerciseDropsItFromTheList() {
        let session = makeSession()
        session.removeExercise("b1")
        XCTAssertTrue(session.exercises.isEmpty)
        XCTAssertTrue(session.isDirty)
    }

    func testReplaceExerciseKeepsTheSameSets() {
        let session = makeSession()
        let originalSets = session.exercises[0].sets
        session.replaceExercise("b1", with: TrainingExerciseOption(id: "e3", name: "Incline Press", isBuiltin: true, primaryMuscleName: "Chest", weightType: "external"))
        XCTAssertEqual(session.exercises[0].exerciseId, "e3")
        XCTAssertEqual(session.exercises[0].exerciseName, "Incline Press")
        XCTAssertEqual(session.exercises[0].sets, originalSets)
        XCTAssertTrue(session.isDirty)
    }

    func testMoveExerciseSwapsOrderAndRespectsBounds() {
        let session = makeSession(exercises: [
            WorkoutEditSession.EditableExercise(id: "b1", exerciseId: "e1", exerciseName: "Bench", sets: []),
            WorkoutEditSession.EditableExercise(id: "b2", exerciseId: "e2", exerciseName: "Row", sets: []),
        ])
        session.moveExercise("b1", delta: -1) // no-op: already first
        XCTAssertEqual(session.exercises.map(\.id), ["b1", "b2"])
        session.moveExercise("b1", delta: 1)
        XCTAssertEqual(session.exercises.map(\.id), ["b2", "b1"])
    }
}
