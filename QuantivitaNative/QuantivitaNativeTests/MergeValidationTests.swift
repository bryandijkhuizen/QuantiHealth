import XCTest
@testable import QuantivitaNative

/// Covers the Merge-activities rework (docs/design/resume/PROMPT.md point 5): min 2
/// activities, same type, no overlap, and the >2h gap warning that still allows merging.
@MainActor
final class MergeValidationTests: XCTestCase {
    private let base = ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z")!

    private func workout(id: String, startOffsetMinutes: Double, durationMinutes: Double = 30, typeCode: Int = 1, sourceBundleIdentifier: String? = "com.apple.health") -> Workout {
        Workout(
            id: id, title: "Run \(id)", startTime: base.addingTimeInterval(startOffsetMinutes * 60),
            durationMinutes: durationMinutes, energyKcal: 200, typeCode: typeCode,
            sourceName: "Apple Watch", sourceBundleIdentifier: sourceBundleIdentifier
        )
    }

    // MARK: - isValidSelection

    func testFewerThanTwoIsInvalid() {
        XCTAssertFalse(MergeValidation.isValidSelection([]))
        XCTAssertFalse(MergeValidation.isValidSelection([workout(id: "a", startOffsetMinutes: 0)]))
    }

    func testTwoCompatibleActivitiesAreValid() {
        let a = workout(id: "a", startOffsetMinutes: 0, durationMinutes: 30)
        let b = workout(id: "b", startOffsetMinutes: 40, durationMinutes: 30)
        XCTAssertTrue(MergeValidation.isValidSelection([a, b]))
    }

    func testDifferentSportTypesAreInvalid() {
        let run = workout(id: "a", startOffsetMinutes: 0, typeCode: 1)
        let ride = workout(id: "b", startOffsetMinutes: 40, typeCode: 3)
        XCTAssertFalse(MergeValidation.isValidSelection([run, ride]))
    }

    func testOverlappingActivitiesAreInvalid() {
        let a = workout(id: "a", startOffsetMinutes: 0, durationMinutes: 30)
        let b = workout(id: "b", startOffsetMinutes: 10, durationMinutes: 30) // starts inside a's 0-30 window
        XCTAssertFalse(MergeValidation.isValidSelection([a, b]))
    }

    func testOrderOfInputDoesNotMatterSelectionIsSortedByStartTime() {
        let a = workout(id: "a", startOffsetMinutes: 0, durationMinutes: 30)
        let b = workout(id: "b", startOffsetMinutes: 40, durationMinutes: 30)
        XCTAssertTrue(MergeValidation.isValidSelection([b, a]))
    }

    // MARK: - eligibility (the "+ Add activity" sheet's per-row rule)

    func testFirstActivityHasNoRestriction() {
        let eligibility = MergeValidation.eligibility(for: workout(id: "a", startOffsetMinutes: 0), alreadySelected: [], stravaQueue: [])
        XCTAssertTrue(eligibility.isSelectable)
        XCTAssertNil(eligibility.warning)
    }

    func testDifferentTypeIsDisabledWithAReason() {
        let selected = [workout(id: "a", startOffsetMinutes: 0, typeCode: 1)]
        let candidate = workout(id: "b", startOffsetMinutes: 40, typeCode: 3)
        let eligibility = MergeValidation.eligibility(for: candidate, alreadySelected: selected, stravaQueue: [])
        XCTAssertFalse(eligibility.isSelectable)
        XCTAssertEqual(eligibility.disabledReason, "Different sport than Running")
    }

    func testOverlappingTimesAreDisabledWithTheOverlappingActivityNamed() {
        let selected = [workout(id: "a", startOffsetMinutes: 0, durationMinutes: 60)]
        let candidate = workout(id: "b", startOffsetMinutes: 30, durationMinutes: 30)
        let eligibility = MergeValidation.eligibility(for: candidate, alreadySelected: selected, stravaQueue: [])
        XCTAssertFalse(eligibility.isSelectable)
        XCTAssertNotNil(eligibility.disabledReason)
        XCTAssertTrue(eligibility.disabledReason?.hasPrefix("Overlaps with") == true)
    }

    func testAlreadyUploadedToStravaIsDisabled() {
        let selected = [workout(id: "a", startOffsetMinutes: 0)]
        let candidate = workout(id: "b", startOffsetMinutes: 40)
        let queue = [StravaQueueItem(id: "b", title: "Run b", startTime: "2026-12-01T10:40:00Z", state: "ready")]
        let eligibility = MergeValidation.eligibility(for: candidate, alreadySelected: selected, stravaQueue: queue)
        XCTAssertFalse(eligibility.isSelectable)
        XCTAssertEqual(eligibility.disabledReason, "Already uploaded to Strava — can't be replaced")
    }

    func testFailedStravaUploadIsStillSelectable() {
        // "failed" is still pending (canUpload), not locked — only ready/existing are.
        let selected = [workout(id: "a", startOffsetMinutes: 0)]
        let candidate = workout(id: "b", startOffsetMinutes: 40)
        let queue = [StravaQueueItem(id: "b", title: "Run b", startTime: "2026-12-01T10:40:00Z", state: "failed")]
        let eligibility = MergeValidation.eligibility(for: candidate, alreadySelected: selected, stravaQueue: queue)
        XCTAssertTrue(eligibility.isSelectable)
    }

    func testGapOverTwoHoursWarnsButStaysSelectable() {
        let selected = [workout(id: "a", startOffsetMinutes: 0, durationMinutes: 30)]
        let candidate = workout(id: "b", startOffsetMinutes: 30 + 180, durationMinutes: 30) // 3h gap
        let eligibility = MergeValidation.eligibility(for: candidate, alreadySelected: selected, stravaQueue: [])
        XCTAssertTrue(eligibility.isSelectable)
        XCTAssertEqual(eligibility.warning, "These are 3 h apart. Still merge?")
    }

    func testGapUnderTwoHoursHasNoWarning() {
        let selected = [workout(id: "a", startOffsetMinutes: 0, durationMinutes: 30)]
        let candidate = workout(id: "b", startOffsetMinutes: 30 + 20, durationMinutes: 30)
        let eligibility = MergeValidation.eligibility(for: candidate, alreadySelected: selected, stravaQueue: [])
        XCTAssertTrue(eligibility.isSelectable)
        XCTAssertNil(eligibility.warning)
    }
}
