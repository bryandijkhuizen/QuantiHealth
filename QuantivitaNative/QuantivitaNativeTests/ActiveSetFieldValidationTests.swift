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
