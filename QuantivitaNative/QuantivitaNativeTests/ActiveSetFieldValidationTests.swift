import XCTest
@testable import QuantivitaNative

final class ActiveSetFieldValidationTests: XCTestCase {
    func testKgAcceptsDecimalsWithPeriodOrComma() {
        XCTAssertEqual(ActiveSetFieldValidation.validatedKg("22.5").value, 22.5)
        XCTAssertEqual(ActiveSetFieldValidation.validatedKg("22,5").value, 22.5)
    }

    func testKgRejectsOutOfRangeValues() {
        guard case .failure(let message) = ActiveSetFieldValidation.validatedKg("500.5") else {
            return XCTFail("500.5 kg should be rejected")
        }
        XCTAssertFalse(message.isEmpty)
        guard case .failure = ActiveSetFieldValidation.validatedKg("-1") else {
            return XCTFail("negative kg should be rejected")
        }
    }

    func testKgRejectsUnparsableInput() {
        guard case .failure = ActiveSetFieldValidation.validatedKg("abc") else {
            return XCTFail("non-numeric kg should be rejected, not silently discarded")
        }
    }

    func testRepsMustBeWholeNumbersWithinRange() {
        XCTAssertEqual(ActiveSetFieldValidation.validatedReps("6").value, 6)
        guard case .failure = ActiveSetFieldValidation.validatedReps("6.5") else {
            return XCTFail("fractional reps should be rejected")
        }
        guard case .failure = ActiveSetFieldValidation.validatedReps("101") else {
            return XCTFail("reps over 100 should be rejected")
        }
    }

    func testRirAcceptsHalfStepsOnly() {
        guard case .success(let value) = ActiveSetFieldValidation.validatedRir("1.5") else {
            return XCTFail("1.5 RIR should be accepted")
        }
        XCTAssertEqual(value, 1.5)
        guard case .failure = ActiveSetFieldValidation.validatedRir("1.3") else {
            return XCTFail("RIR not on a 0.5 step should be rejected")
        }
        guard case .failure = ActiveSetFieldValidation.validatedRir("10.5") else {
            return XCTFail("RIR above 10 should be rejected")
        }
    }

    func testEmptyRirClearsRatherThanFailing() {
        guard case .success(let value) = ActiveSetFieldValidation.validatedRir("") else {
            return XCTFail("empty RIR should succeed with nil, not fail")
        }
        XCTAssertNil(value)
        guard case .success(let blankValue) = ActiveSetFieldValidation.validatedRir("   ") else {
            return XCTFail("blank RIR should succeed with nil, not fail")
        }
        XCTAssertNil(blankValue)
    }

    func testFormatDropsTrailingZeroButKeepsOneDecimalPlace() {
        // format() is locale-aware (comma on a Dutch/EU device, same as the rest of the
        // app), so round-trip through parseDecimal instead of asserting one fixed string.
        XCTAssertEqual(ActiveSetFieldValidation.format(30), "30")
        XCTAssertEqual(ActiveSetFieldValidation.parseDecimal(ActiveSetFieldValidation.format(22.5)), 22.5)
    }
}

final class ActiveSetNumberAndSaveTests: XCTestCase {
    func testWholeNumberRefusesValuesIntCannotHold() {
        XCTAssertEqual(ActiveSetFieldValidation.wholeNumber(12), 12)
        XCTAssertNil(ActiveSetFieldValidation.wholeNumber(.nan))
        XCTAssertNil(ActiveSetFieldValidation.wholeNumber(.infinity))
        // What a long row of digits in a number field parses to.
        XCTAssertNil(ActiveSetFieldValidation.wholeNumber(ActiveSetFieldValidation.parseDecimal("99999999999999999999999") ?? 0))
    }

    func testOlderSnapshotWithSaveFlagStillDecodes() throws {
        let json = #"{"id":"7B1F5C0E-0000-4000-8000-000000000001","weightKg":60,"reps":8,"isWarmup":false,"isSaving":true}"#
        let draft = try JSONDecoder().decode(ActiveSetDraft.self, from: Data(json.utf8))
        XCTAssertEqual(draft.reps, 8)
        XCTAssertFalse(draft.isSaving, "a restored set must not look like it is still being saved")
    }

    /// Reps and then RIR filled in quickly: the second commit arrives while the first insert
    /// is still on its way. That used to insert the set twice.
    @MainActor
    func testEditDuringFirstSaveBecomesAnUpdateNotASecondInsert() async {
        let session = ActiveWorkoutSession()
        var exercise = ActiveExercise(id: "block", exerciseId: "exercise", name: "Squat", weightType: "standard")
        let draft = ActiveSetDraft(weightKg: 60, reps: 8)
        exercise.sets = [draft]
        session.exercises = [exercise]

        var saves: [(serverId: String?, rir: Double?)] = []
        var releaseFirstSave: CheckedContinuation<Void, Never>?
        let save: (ActiveSetDraft) async -> String? = { set in
            saves.append((set.serverId, set.rir))
            if saves.count == 1 { await withCheckedContinuation { releaseFirstSave = $0 } }
            return "server-set"
        }

        let first = Task { @MainActor in await session.commitSet(id: draft.id, save: save) }
        while releaseFirstSave == nil { await Task.yield() }
        session.exercises[0].sets[0].rir = 2
        await session.commitSet(id: draft.id, save: save) // returns at once: a save is under way
        XCTAssertEqual(saves.count, 1)
        releaseFirstSave?.resume()
        await first.value

        XCTAssertEqual(saves.count, 2)
        XCTAssertNil(saves[0].serverId, "the first save is the insert")
        XCTAssertEqual(saves[1].serverId, "server-set", "the second save updates that same row")
        XCTAssertEqual(saves[1].rir, 2)
        XCTAssertFalse(session.exercises[0].sets[0].isSaving)
        XCTAssertEqual(session.exercises[0].sets[0].serverId, "server-set")
    }
}
