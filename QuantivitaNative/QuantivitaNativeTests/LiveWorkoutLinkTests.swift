import XCTest
@testable import QuantivitaNative

final class LiveWorkoutLinkTests: XCTestCase {
    func testUnknownExternalIdCreatesANewWorkout() {
        let resolution = LiveWorkoutLink.resolution(for: "workout-1", existing: [])
        XCTAssertEqual(resolution, .create)
    }

    func testKnownExternalIdUpdatesTheExistingQuantivitaWorkout() {
        let uuid = UUID()
        let existing = [LiveWorkoutLink.ExistingWorkout(hkWorkoutUUID: uuid, externalId: "workout-1", isQuantivitaOwned: true)]

        let resolution = LiveWorkoutLink.resolution(for: "workout-1", existing: existing)

        XCTAssertEqual(resolution, .update(hkWorkoutUUID: uuid))
    }

    func testRepeatedSaveOfTheSameWorkoutNeverCreatesASecondOne() {
        let uuid = UUID()
        let existing = [LiveWorkoutLink.ExistingWorkout(hkWorkoutUUID: uuid, externalId: "workout-1", isQuantivitaOwned: true)]

        let first = LiveWorkoutLink.resolution(for: "workout-1", existing: existing)
        let second = LiveWorkoutLink.resolution(for: "workout-1", existing: existing)

        XCTAssertEqual(first, second)
        if case .create = first { XCTFail("second save of the same externalId must not create a duplicate") }
    }

    func testOverlappingWorkoutFromAnotherAppIsNeverTreatedAsAnUpdate() {
        // Same externalId happening to appear in another app's metadata (or a coincidental
        // match) must never cause Quantivita to "update" a workout it did not write itself.
        let uuid = UUID()
        let notOurs = [LiveWorkoutLink.ExistingWorkout(hkWorkoutUUID: uuid, externalId: "workout-1", isQuantivitaOwned: false)]

        let resolution = LiveWorkoutLink.resolution(for: "workout-1", existing: notOurs)

        XCTAssertEqual(resolution, .create)
    }

    func testUnrelatedQuantivitaWorkoutsAreIgnored() {
        let existing = [
            LiveWorkoutLink.ExistingWorkout(hkWorkoutUUID: UUID(), externalId: "workout-2", isQuantivitaOwned: true),
            LiveWorkoutLink.ExistingWorkout(hkWorkoutUUID: UUID(), externalId: "workout-3", isQuantivitaOwned: true),
        ]

        let resolution = LiveWorkoutLink.resolution(for: "workout-1", existing: existing)

        XCTAssertEqual(resolution, .create)
    }

    func testSessionMetadataCarriesNameSetsAndVolume() {
        let metadata = LiveWorkoutLink.sessionMetadata(name: "Push day", exerciseNames: ["Bench Press", "OHP"], totalSets: 9, totalVolumeKg: 1234.5)

        XCTAssertEqual(metadata[LiveWorkoutLink.workoutNameMetadataKey] as? String, "Push day")
        XCTAssertEqual(metadata[LiveWorkoutLink.exerciseNamesMetadataKey] as? String, "Bench Press, OHP")
        XCTAssertEqual(metadata[LiveWorkoutLink.totalSetsMetadataKey] as? Int, 9)
        XCTAssertEqual(metadata[LiveWorkoutLink.totalVolumeKgMetadataKey] as? Double, 1234.5)
    }

    func testSessionMetadataOmitsExerciseNamesWhenEmpty() {
        let metadata = LiveWorkoutLink.sessionMetadata(name: "Empty workout", exerciseNames: [], totalSets: 0, totalVolumeKg: 0)

        XCTAssertNil(metadata[LiveWorkoutLink.exerciseNamesMetadataKey])
        XCTAssertEqual(metadata[LiveWorkoutLink.workoutNameMetadataKey] as? String, "Empty workout")
    }
}
