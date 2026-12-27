import XCTest
@testable import QuantivitaNative

final class MergeValidationTests: XCTestCase {
    private func workout(start: Date, durationMinutes: Double, typeCode: Int) -> Workout {
        Workout(id: UUID().uuidString, title: "Run", startTime: start, durationMinutes: durationMinutes, energyKcal: 0, typeCode: typeCode)
    }

    func testFewerThanTwoIsInvalid() {
        XCTAssertFalse(MergeValidation.isValidSelection([workout(start: .now, durationMinutes: 30, typeCode: 1)]))
    }

    func testDifferentTypesAreInvalid() {
        let a = workout(start: Date(timeIntervalSince1970: 0), durationMinutes: 30, typeCode: 1)
        let b = workout(start: Date(timeIntervalSince1970: 2400), durationMinutes: 30, typeCode: 3)
        XCTAssertFalse(MergeValidation.isValidSelection([a, b]))
    }

    func testOverlappingSameTypeIsInvalid() {
        let a = workout(start: Date(timeIntervalSince1970: 0), durationMinutes: 60, typeCode: 1)
        let b = workout(start: Date(timeIntervalSince1970: 1800), durationMinutes: 30, typeCode: 1) // starts mid-a
        XCTAssertFalse(MergeValidation.isValidSelection([a, b]))
    }

    func testBackToBackSameTypeIsValid() {
        let a = workout(start: Date(timeIntervalSince1970: 0), durationMinutes: 30, typeCode: 1)
        let b = workout(start: Date(timeIntervalSince1970: 1800), durationMinutes: 30, typeCode: 1) // starts exactly when a ends
        XCTAssertTrue(MergeValidation.isValidSelection([a, b]))
    }

    func testShortGapHasNoWarning() {
        let a = workout(start: Date(timeIntervalSince1970: 0), durationMinutes: 30, typeCode: 1)
        let b = workout(start: Date(timeIntervalSince1970: 1800 + 600), durationMinutes: 30, typeCode: 1) // 10 min gap
        XCTAssertFalse(MergeValidation.hasLongGap([a, b]))
    }

    func testOverTwoHourGapWarnsButStaysValid() {
        let a = workout(start: Date(timeIntervalSince1970: 0), durationMinutes: 30, typeCode: 1)
        let b = workout(start: Date(timeIntervalSince1970: 1800 + 3 * 3600), durationMinutes: 30, typeCode: 1) // 3h gap
        XCTAssertTrue(MergeValidation.isValidSelection([a, b]))
        XCTAssertTrue(MergeValidation.hasLongGap([a, b]))
    }

    private func recording(_ id: String, start: TimeInterval, bundle: String?, name: String? = nil) -> Workout {
        Workout(
            id: id, title: "Run", startTime: Date(timeIntervalSince1970: start), durationMinutes: 30, energyKcal: 0,
            typeCode: 1, sourceName: name, sourceBundleIdentifier: bundle
        )
    }

    func testSplitSuggestionNeedsTheSameSource() {
        // 30 minutes, a 5 minute gap, then the second recording.
        let sameApp = [recording("a", start: 0, bundle: "com.apple.watch"), recording("b", start: 2100, bundle: "com.apple.watch")]
        XCTAssertEqual(SplitRunCandidate.detect(in: sameApp).map(\.id), ["a"])

        let twoDevices = [recording("a", start: 0, bundle: "com.apple.watch"), recording("b", start: 2100, bundle: "com.garmin.connect")]
        XCTAssertTrue(SplitRunCandidate.detect(in: twoDevices).isEmpty)

        let namesOnly = [recording("a", start: 0, bundle: nil, name: "Watch"), recording("b", start: 2100, bundle: nil, name: "Bike computer")]
        XCTAssertTrue(SplitRunCandidate.detect(in: namesOnly).isEmpty)
    }
}
