import XCTest
@testable import QuantivitaNative

/// Covers the logging-flow fixes in fix/logging-flow: block sort order, volume/1RM excluding
/// warm-up sets, and the write payloads always carrying a non-empty client id (never sent as
/// null — the root cause of the workout_exercise_blocks 23502 bug this branch fixes).
@MainActor
final class ActiveWorkoutSessionTests: XCTestCase {
    // MARK: - Block sort order (§2c)

    func testNextSortOrderIsOnePastTheHighestExisting() {
        XCTAssertEqual(ActiveWorkoutSession.nextSortOrder(after: []), 0)
        let exercises = [makeExercise(sortOrder: 0), makeExercise(sortOrder: 1), makeExercise(sortOrder: 2)]
        XCTAssertEqual(ActiveWorkoutSession.nextSortOrder(after: exercises), 3)
    }

    func testNextSortOrderIsNotJustCountOnceAnExerciseIsRemoved() {
        // Exercise at sort_order 1 removed, leaving a gap — exercises.count (1) would collide
        // with the still-existing block at sort_order 0; max+1 (2) does not.
        let exercises = [makeExercise(sortOrder: 2)]
        XCTAssertEqual(ActiveWorkoutSession.nextSortOrder(after: exercises), 3)
        XCTAssertNotEqual(ActiveWorkoutSession.nextSortOrder(after: exercises), exercises.count)
    }

    // MARK: - Sets: add / edit / remove, volume, estimated 1RM, warm-up exclusion

    func testAddSetCopiesTheLastSetsWeightAndReps() {
        let session = ActiveWorkoutSession()
        session.exercises = [makeExercise(sortOrder: 0)]
        session.addSet(exerciseIndex: 0)
        session.exercises[0].sets[0].weightKg = 60
        session.exercises[0].sets[0].reps = 8
        session.addSet(exerciseIndex: 0)
        XCTAssertEqual(session.exercises[0].sets.count, 2)
        XCTAssertEqual(session.exercises[0].sets[1].weightKg, 60)
        XCTAssertEqual(session.exercises[0].sets[1].reps, 8)
    }

    func testTotalVolumeCountsOnlyCommittedWorkingSets() {
        let session = ActiveWorkoutSession()
        var exercise = makeExercise(sortOrder: 0)
        exercise.sets = [
            draft(weightKg: 100, reps: 5, serverId: "a", isWarmup: false), // 500 kg, counts
            draft(weightKg: 40, reps: 10, serverId: "b", isWarmup: true), // warm-up, excluded
            draft(weightKg: 80, reps: 5, serverId: nil, isWarmup: false), // not yet committed, excluded
        ]
        session.exercises = [exercise]
        XCTAssertEqual(session.totalVolumeKg, 500)
        XCTAssertEqual(session.totalSetsLogged, 2) // the two with a serverId, warm-up included
    }

    func testBestEstimated1RMExcludesWarmupAndUncommittedSets() {
        let session = ActiveWorkoutSession()
        var exercise = makeExercise(sortOrder: 0)
        exercise.sets = [
            draft(weightKg: 100, reps: 5, serverId: "a", isWarmup: false), // Epley: 100*(1+5/30) ≈ 116.67
            draft(weightKg: 140, reps: 3, serverId: "b", isWarmup: true), // heavier, but a warm-up
            draft(weightKg: 130, reps: 3, serverId: nil, isWarmup: false), // heavier, but not committed
        ]
        session.exercises = [exercise]
        let best = try! XCTUnwrap(session.bestEstimated1RM(exerciseIndex: 0))
        XCTAssertEqual(best, epley1RM(weight: 100, reps: 5), accuracy: 0.001)
    }

    func testBestEstimated1RMIsNilWithNoEligibleSets() {
        let session = ActiveWorkoutSession()
        session.exercises = [makeExercise(sortOrder: 0)]
        XCTAssertNil(session.bestEstimated1RM(exerciseIndex: 0))
    }

    func testEpley1RMFormula() {
        XCTAssertEqual(epley1RM(weight: 100, reps: 0), 100, accuracy: 0.001) // guarded: 0 reps, no multiplier applied
        XCTAssertEqual(epley1RM(weight: 100, reps: 10), 100 * (1 + 10.0 / 30.0), accuracy: 0.001)
        XCTAssertEqual(epley1RM(weight: 0, reps: 10), 0) // guarded: no weight, no estimate above 0
    }

    // MARK: - Write payloads always carry a non-empty id, never null (§2b)

    func testTrainingWorkoutPayloadAlwaysHasANonEmptyId() {
        let payload = APIClient().trainingWorkoutPayload(title: "Push day", startTime: .now)
        let id = try! XCTUnwrap(payload["id"] as? String)
        XCTAssertFalse(id.isEmpty)
        XCTAssertNotNil(UUID(uuidString: id))
    }

    func testTrainingExercisePayloadAlwaysHasANonEmptyId() {
        let payload = APIClient().trainingExercisePayload(exerciseId: "ex-1", sortOrder: 0, sets: [])
        let id = try! XCTUnwrap(payload["id"] as? String)
        XCTAssertNotNil(UUID(uuidString: id))
    }

    func testTrainingSetPayloadsAlwaysHaveANonEmptyIdEvenWithAllOptionalFieldsNil() {
        let input = TrainingSetInput(weightKg: nil, reps: nil, rir: nil, side: nil, isWarmup: false)
        let payload = APIClient().trainingSetCreatePayload(workoutId: "w", exerciseId: "e", exerciseBlockId: "b", set: input)
        let id = try! XCTUnwrap(payload["id"] as? String)
        XCTAssertNotNil(UUID(uuidString: id))
        // The optional set fields are allowed to be explicit null (they're genuinely nullable
        // columns); the id must never be among them.
        let setPayload = try! XCTUnwrap(payload["set"] as? [String: Any])
        XCTAssertTrue(setPayload["weightKg"] is NSNull)
    }

    func testRepeatedPayloadsForTheSameLogicalAddGetDifferentIdsPerCall() {
        // Documents the known boundary (see fix/logging-flow's report): each call generates
        // its own id, so idempotency covers one request's own retried delivery, not a second,
        // separate call made after the user re-taps following an error.
        let a = APIClient().trainingWorkoutPayload(title: "Push day", startTime: .now)
        let b = APIClient().trainingWorkoutPayload(title: "Push day", startTime: .now)
        XCTAssertNotEqual(a["id"] as? String, b["id"] as? String)
    }

    // MARK: - Helpers

    private func makeExercise(sortOrder: Int) -> ActiveExercise {
        ActiveExercise(id: "block-\(sortOrder)", exerciseId: "exercise-1", name: "Bench press", weightType: "total", muscleGroup: "Chest", sortOrder: sortOrder)
    }

    private func draft(weightKg: Double, reps: Int, serverId: String?, isWarmup: Bool) -> ActiveSetDraft {
        var draft = ActiveSetDraft()
        draft.weightKg = weightKg
        draft.reps = reps
        draft.serverId = serverId
        draft.isWarmup = isWarmup
        return draft
    }
}
