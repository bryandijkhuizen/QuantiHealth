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

    func testMakeSetDraftFillsInEveryFieldFromTheAddSetSheet() {
        let draft = ActiveWorkoutSession.makeSetDraft(weightKg: 60, reps: 8, rir: 2, side: "left", isWarmup: true)
        XCTAssertEqual(draft.weightKg, 60)
        XCTAssertEqual(draft.reps, 8)
        XCTAssertEqual(draft.rir, 2)
        XCTAssertEqual(draft.side, "left")
        XCTAssertTrue(draft.isWarmup)
        XCTAssertNil(draft.serverId) // not yet committed — commitSet's insert path sets this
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

    // MARK: - Number-field guards: Int(Double)/JSONSerialization both crash (don't throw) on
    // NaN or an out-of-range value, which a live decimal-pad TextField binding can produce
    // mid-edit (a cleared field, a long run of fat-fingered digits) — this is the crash fixed
    // in the Add/Edit set sheet and the active-workout table's inline kg/reps fields.

    func testSafeRepsCountNeverTrapsOnNonFiniteOrOutOfRangeInput() {
        XCTAssertEqual(safeRepsCount(.nan), 0)
        XCTAssertEqual(safeRepsCount(.infinity), 0) // not finite either — same crash risk as NaN
        XCTAssertEqual(safeRepsCount(-5), 0)
        XCTAssertEqual(safeRepsCount(1e30), 9_999) // finite but would overflow Int(_:) if converted directly
        XCTAssertEqual(safeRepsCount(8), 8)
    }

    func testSafeWeightKgNeverTrapsOnNonFiniteInput() {
        XCTAssertEqual(safeWeightKg(.nan), 0)
        XCTAssertEqual(safeWeightKg(.infinity), 0)
        XCTAssertEqual(safeWeightKg(-5), 0)
        XCTAssertEqual(safeWeightKg(60), 60)
    }

    // MARK: - Reading a stale (exerciseIndex, setIndex) after Finish/Discard resets exercises
    // must never trap (TestFlight build 57 crash: EXC_BREAKPOINT, "Index out of range" inside
    // RDActiveWorkoutScreen.weightBinding's getter closure, right after Finish workout called
    // session.reset() — SwiftUI's attribute graph re-invoked the row's Binding getter, bound
    // to a captured index, in the same render pass that had already emptied `exercises`,
    // before the row itself was torn down). Every Binding getter and sheet-presentation
    // closure in RDActiveWorkoutScreen/RDSetEntryScreen now reads through exercise(at:)/
    // set(exerciseIndex:setIndex:) instead of subscripting exercises directly — this test
    // covers those two accessors, the shared root cause fixed in both screens.

    func testExerciseAtAndSetReturnNilInsteadOfTrappingOnceExercisesHasBeenReset() {
        let session = ActiveWorkoutSession()
        var exercise = makeExercise(sortOrder: 0)
        exercise.sets = [draft(weightKg: 60, reps: 8, serverId: "s1", isWarmup: false)]
        session.exercises = [exercise]

        // Sanity: valid indices resolve before the reset.
        XCTAssertNotNil(session.exercise(at: 0))
        XCTAssertEqual(session.set(exerciseIndex: 0, setIndex: 0)?.weightKg, 60)

        // What Finish/Discard does synchronously (ActiveWorkoutSession.reset()) while a row
        // bound to the now-stale (0, 0) pair can still be re-read by SwiftUI this same pass.
        session.exercises = []

        XCTAssertNil(session.exercise(at: 0))
        XCTAssertNil(session.set(exerciseIndex: 0, setIndex: 0))
        // Also out of range within a non-empty array (e.g. the last set of two was removed).
        session.exercises = [exercise]
        XCTAssertNil(session.set(exerciseIndex: 0, setIndex: 5))
    }

    // MARK: - Resume workout (max one in-progress, live timer, resume summary, stale prompt)

    func testStartingASecondWorkoutWhileOneIsActiveIsANoOp() async {
        let session = ActiveWorkoutSession()
        let existing = makeTrainingWorkout(id: "w-1", title: "Push day")
        session.isActive = true
        session.workout = existing
        // The one-active-workout-per-user guard in start() must return immediately, before
        // ever calling AppModel — if it didn't, this would also attempt a network request
        // with no account configured.
        await session.start(title: "Second workout", model: AppModel())
        XCTAssertTrue(session.isActive)
        XCTAssertEqual(session.workout?.id, "w-1")
        XCTAssertEqual(session.workout?.title, "Push day")
    }

    func testElapsedSecondsIsAlwaysNowMinusStartedAtNotAnIndependentCounter() {
        let startedAt = Date().addingTimeInterval(-125)
        XCTAssertEqual(ActiveWorkoutSession.elapsedSeconds(startedAt: startedAt, now: startedAt.addingTimeInterval(125)), 125)
        // Negative clock skew (e.g. right at the start, before any rounding) never goes negative.
        XCTAssertEqual(ActiveWorkoutSession.elapsedSeconds(startedAt: startedAt, now: startedAt.addingTimeInterval(-5)), 0)
    }

    func testResumeSummaryIsNilWithNoActiveWorkout() {
        let session = ActiveWorkoutSession()
        XCTAssertNil(session.resumeSummary)
    }

    func testResumeSummaryReportsCountsAndLastLoggedSet() {
        let session = ActiveWorkoutSession()
        session.workout = makeTrainingWorkout(id: "w-1", title: "Push day")
        session.isActive = true
        var bench = makeExercise(sortOrder: 0)
        bench.name = "Bench press"
        bench.sets = [draft(weightKg: 60, reps: 8, serverId: "s1", isWarmup: false)]
        var squat = makeExercise(sortOrder: 1)
        squat.name = "Squat"
        squat.sets = [
            draft(weightKg: 100, reps: 5, serverId: "s2", isWarmup: false),
            draft(weightKg: 80, reps: 5, serverId: nil, isWarmup: false), // not yet committed
        ]
        session.exercises = [bench, squat]

        let summary = try! XCTUnwrap(session.resumeSummary)
        XCTAssertEqual(summary.title, "Push day")
        XCTAssertEqual(summary.exerciseCount, 2)
        XCTAssertEqual(summary.setCount, 2) // only the two committed sets
        XCTAssertEqual(summary.lastSetDescription, "Squat · 100 kg × 5")
    }

    func testResumeIfNeededSurfacesStalePromptInsteadOfSilentlyResumingPast12Hours() {
        let defaults = UserDefaults.standard
        let key = "activeWorkoutSession.snapshot"
        let original = defaults.data(forKey: key)
        defer { defaults.set(original, forKey: key) } // restore whatever was there, if anything

        let staleStart = Date().addingTimeInterval(-13 * 3600)
        let workout = makeTrainingWorkout(id: "w-stale", title: "Old push day")
        var exercise = makeExercise(sortOrder: 0)
        let lastSetTime = Date().addingTimeInterval(-12.5 * 3600)
        var committed = draft(weightKg: 60, reps: 8, serverId: "s1", isWarmup: false)
        committed.committedAt = lastSetTime
        exercise.sets = [committed]

        struct Snapshot: Codable {
            let workout: TrainingWorkout
            let startedAt: Date
            let exercises: [ActiveExercise]
            let restEndDate: Date?
        }
        let snapshot = Snapshot(workout: workout, startedAt: staleStart, exercises: [exercise], restEndDate: nil)
        defaults.set(try! JSONEncoder().encode(snapshot), forKey: key)

        let session = ActiveWorkoutSession()
        session.resumeIfNeeded()

        XCTAssertFalse(session.isActive) // not silently resumed
        let prompt = try! XCTUnwrap(session.staleWorkoutPrompt)
        XCTAssertEqual(prompt.workoutTitle, "Old push day")
        XCTAssertEqual(prompt.lastActivityAt.timeIntervalSince1970, lastSetTime.timeIntervalSince1970, accuracy: 0.001)
    }

    func testResumeIfNeededResumesSilentlyWhenWithin12Hours() {
        let defaults = UserDefaults.standard
        let key = "activeWorkoutSession.snapshot"
        let original = defaults.data(forKey: key)
        defer { defaults.set(original, forKey: key) }

        let recentStart = Date().addingTimeInterval(-30 * 60)
        let workout = makeTrainingWorkout(id: "w-recent", title: "Recent push day")
        struct Snapshot: Codable {
            let workout: TrainingWorkout
            let startedAt: Date
            let exercises: [ActiveExercise]
            let restEndDate: Date?
        }
        let snapshot = Snapshot(workout: workout, startedAt: recentStart, exercises: [], restEndDate: nil)
        defaults.set(try! JSONEncoder().encode(snapshot), forKey: key)

        let session = ActiveWorkoutSession()
        session.resumeIfNeeded()

        XCTAssertTrue(session.isActive)
        XCTAssertNil(session.staleWorkoutPrompt)
        XCTAssertEqual(session.workout?.id, "w-recent")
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

    private func makeTrainingWorkout(id: String, title: String) -> TrainingWorkout {
        TrainingWorkout(id: id, title: title, startTime: ISO8601DateFormatter().string(from: .now), endTime: nil, createdAt: ISO8601DateFormatter().string(from: .now))
    }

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
