import XCTest
@testable import ProgressaNative

@MainActor
final class SetEntryTests: XCTestCase {
    private let defaults = UserDefaults(suiteName: "sets-\(UUID())")!
    private let writer = FakeSetWriter()
    private let rules = SetFieldRules(locale: Locale(identifier: "en_US"))

    private func makeStore() -> SetEntryStore {
        let store = SetEntryStore(defaults: defaults)
        store.writer = writer
        return store
    }

    private var bench: ProgressaExercise { writer.workout.exercises[0] }

    // MARK: Fields and RIR

    func testRirIsOptionalAndGoesInHalvesFromZeroToTen() {
        XCTAssertEqual(rules.validate("", .rir), .value(nil))
        XCTAssertEqual(rules.validate("1,5", .rir), .value(1.5))
        XCTAssertEqual(rules.validate("0", .rir), .value(0))
        XCTAssertEqual(rules.validate("1.3", .rir), .invalid("RIR in steps of 0.5"))
        XCTAssertEqual(rules.validate("11", .rir), .invalid("0–10 RIR"))
        XCTAssertEqual(rules.stepped("", .rir, by: 1), "0.5")
        XCTAssertEqual(rules.stepped("0", .rir, by: -1), "0")
    }

    func testWeightAndRepsAreCheckedAndNeverChangedSilently() {
        XCTAssertEqual(rules.validate("72.5", .weight), .value(72.5))
        XCTAssertEqual(rules.validate("501", .weight), .invalid("0–500 kg"))
        XCTAssertEqual(rules.validate("abc", .weight), .invalid("Enter a number"))
        XCTAssertEqual(rules.validate("8.5", .reps), .invalid("Whole reps only"))
        XCTAssertEqual(rules.validate("", .reps), .invalid("Enter reps"))
        XCTAssertEqual(rules.stepped("60", .weight, by: 1), "62.5")
        XCTAssertEqual(SetFieldRules(usesPounds: true, locale: Locale(identifier: "en_US")).stepped("135", .weight, by: 1), "140")
    }

    func testAnUntouchedPoundValueIsNotWrittenBackRounded() {
        let editor = SetFieldEditor()
        editor.rules = SetFieldRules(usesPounds: true, locale: Locale(identifier: "en_US"))
        let row = SetRow(id: "a", workoutId: "w", blockId: "b", values: SetValues(weightKg: 60, reps: 8), baseKg: 0, state: .saved, isNew: false)
        let field = SetFieldEditor.Field(rowId: "a", kind: .weight)
        editor.type("132.28", in: field)
        XCTAssertNil(editor.take(field, row: row))
    }

    func testNextGoesThroughTheFieldsAndOnToTheNextSet() {
        let rows = ["a", "b"].map { SetRow(id: $0, workoutId: "w", blockId: "x", values: SetValues(), baseKg: 0, state: .saved, isNew: false) }
        let editor = SetFieldEditor()
        XCTAssertEqual(editor.next(after: .init(rowId: "a", kind: .weight), in: rows), .init(rowId: "a", kind: .reps))
        XCTAssertEqual(editor.next(after: .init(rowId: "a", kind: .rir), in: rows), .init(rowId: "b", kind: .weight))
        XCTAssertNil(editor.next(after: .init(rowId: "b", kind: .rir), in: rows))
    }

    // MARK: Logging

    func testANewSetIsLoggedOnceUnderItsOwnIdWithRir() async {
        let store = makeStore()
        var logged = 0
        store.onSetLogged = { logged += 1 }
        let id = store.addSet(to: bench, in: "w")
        XCTAssertEqual(store.row(id, in: "w")?.values, SetValues(weightKg: 60, reps: 8))

        await store.commit(SetValues(weightKg: 62.5, reps: 7, rir: 1.5), to: store.row(id, in: "w")!)

        XCTAssertEqual(writer.calls, ["log \(id)"])
        XCTAssertEqual(bench.sets.last?.rir, 1.5)
        XCTAssertEqual(store.row(id, in: "w")?.state, .saved)
        XCTAssertEqual(store.unsavedCount(in: "w"), 0)
        XCTAssertEqual(logged, 1)
    }

    func testAFailedSetIsKeptOverARestartAndTriedAgainWithTheSameId() async {
        writer.fails = true
        let store = makeStore()
        let id = store.addSet(to: bench, in: "w")
        await store.save(id)
        XCTAssertEqual(store.row(id, in: "w")?.state, .failed)

        let restarted = makeStore()
        XCTAssertEqual(restarted.row(id, in: "w")?.values, SetValues(weightKg: 60, reps: 8))
        writer.fails = false
        await store.retry(in: "w")
        XCTAssertEqual(writer.calls, ["log \(id)", "log \(id)"])
        XCTAssertEqual(store.unsavedCount(in: "w"), 0)
    }

    func testAnEditDuringTheSaveFollowsAsAnUpdate() async {
        let store = makeStore()
        let id = store.addSet(to: bench, in: "w")
        writer.duringLog = { store.stage(SetValues(weightKg: 60, reps: 9), to: store.row(id, in: "w")!) }
        await store.save(id)
        XCTAssertEqual(writer.calls, ["log \(id)", "update \(id)"])
        XCTAssertEqual(bench.sets.last?.reps, 9)
    }

    func testASetRemovedDuringTheSaveIsTakenOffTheServer() async {
        let store = makeStore()
        let id = store.addSet(to: bench, in: "w")
        writer.duringLog = { await store.remove(store.row(id, in: "w")!) }
        await store.save(id)
        XCTAssertEqual(writer.calls, ["log \(id)", "delete \(id)"])
        XCTAssertNil(store.row(id, in: "w"))
    }

    func testTheBaseWeightStaysAndIsPartOfTheTotalThatIsSent() async {
        writer.workout.exercises[0].sets = [ProgressaWorkoutSet(id: "one", baseWeightKg: 20, weightKg: 80, reps: 8, isWarmup: false)]
        let store = makeStore()
        let row = store.row("one", in: "w")!
        XCTAssertEqual(row.values.weightKg, 60)
        await store.commit(SetValues(weightKg: 65, reps: 8), to: row)
        XCTAssertEqual(writer.updates.last?.weightKg, 85)
    }

    // MARK: Previous sets

    func testPreviousSetsFillTheMatchingSet() async {
        writer.previous = [ProgressaSetInput(weightKg: 55, reps: 10), ProgressaSetInput(weightKg: 57.5, reps: 9)]
        let store = makeStore()
        await store.loadPrevious(for: writer.workout)
        XCTAssertEqual(store.previousSets(for: bench, in: "w").map(rules.previousText), ["55 × 10", "57.5 × 9"])

        await store.fillFromPrevious(store.row("one", in: "w")!, index: 0)
        XCTAssertEqual(bench.sets[0].weightKg, 55)
        XCTAssertEqual(bench.sets[0].reps, 10)
    }

    func testPreviousSetsStayVisibleAfterFinishing() async {
        writer.previous = [ProgressaSetInput(weightKg: 55, reps: 10)]
        let store = makeStore()
        await store.loadPrevious(for: writer.workout)
        store.forget(workoutId: "w")
        XCTAssertEqual(store.previousSets(for: bench, in: "w").count, 1)
        store.forgetEverything()
        XCTAssertTrue(store.previousSets(for: bench, in: "w").isEmpty)
    }

    func testTheFirstSetOfAnExerciseStartsFromLastTime() async {
        writer.workout.exercises[0].sets = []
        writer.previous = [ProgressaSetInput(weightKg: 55, reps: 10)]
        let store = makeStore()
        await store.loadPrevious(for: writer.workout)
        let id = store.addSet(to: bench, in: "w")
        XCTAssertEqual(store.row(id, in: "w")?.values, SetValues(weightKg: 55, reps: 10))
        XCTAssertTrue(writer.calls.isEmpty)
    }
}

@MainActor
private final class FakeSetWriter: WorkoutSetWriting {
    var workout = ProgressaWorkout(
        id: "w", title: "Push", createdAt: .now,
        exercises: [ProgressaExercise(id: "block", exerciseId: "bench", name: "Bench", sets: [ProgressaWorkoutSet(id: "one", weightKg: 60, reps: 8, isWarmup: false)])],
        startedAt: .now
    )
    var previous: [ProgressaSetInput] = []
    var calls: [String] = []
    var updates: [ProgressaSetInput] = []
    var fails = false
    var duringLog: (() async -> Void)?

    func workout(id: String) -> ProgressaWorkout? { id == workout.id ? workout : nil }

    func logSet(_ values: SetValues, id: String, workoutId: String, blockId: String) async -> Bool {
        calls.append("log \(id)")
        await duringLog?()
        guard !fails else { return false }
        workout.exercises[0].sets.append(ProgressaWorkoutSet(id: id, weightKg: values.weightKg, reps: values.reps, rir: values.rir, side: values.side, isWarmup: values.isWarmup))
        return true
    }

    func updateSet(_ input: ProgressaSetInput, workoutId: String, blockId: String, setId: String) async -> Bool {
        calls.append("update \(setId)")
        updates.append(input)
        guard !fails, let index = workout.exercises[0].sets.firstIndex(where: { $0.id == setId }) else { return false }
        workout.exercises[0].sets[index].weightKg = input.weightKg
        workout.exercises[0].sets[index].reps = input.reps
        workout.exercises[0].sets[index].rir = input.rir
        return true
    }

    func deleteSet(workoutId: String, blockId: String, setId: String) async {
        calls.append("delete \(setId)")
        workout.exercises[0].sets.removeAll { $0.id == setId }
    }

    func previousSets(exerciseId: String, before workout: ProgressaWorkout) async -> [ProgressaSetInput]? { previous }
}
