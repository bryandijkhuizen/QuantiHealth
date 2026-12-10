import XCTest
@testable import QuantivitaNative

/// Covers the Strava-consolidation redesign (docs/design/resume/PROMPT.md): one canonical
/// status mapping, shared by every screen that used to derive its own (RDWorkoutLogScreen,
/// RDWorkoutDetailScreen, RDHealthTodayScreen, RDTrainingTodayScreen, RDTrainingLogScreen).
@MainActor
final class StravaUploadServiceTests: XCTestCase {
    func testNotOnStravaShowsUploadAction() {
        let status = StravaUploadService.status(forWorkoutId: "w1", in: [item(id: "w1", state: "pending")])
        XCTAssertEqual(status.chipText, "Not on Strava")
        XCTAssertEqual(status.chipTone, .strava)
        XCTAssertEqual(status.actionTitle, "Upload")
        XCTAssertNil(status.activityURL)
    }

    func testWorkoutWithNoQueueEntryAtAllAlsoShowsUploadAction() {
        // A workout the queue doesn't know about yet — same as "pending", not a crash/blank.
        let status = StravaUploadService.status(forWorkoutId: "unknown", in: [item(id: "w1", state: "pending")])
        XCTAssertEqual(status.chipText, "Not on Strava")
        XCTAssertEqual(status.actionTitle, "Upload")
    }

    func testOnStravaShowsNoActionButtonAndACheckableActivityLink() {
        let ready = item(id: "w1", state: "ready", activityId: "123456")
        let status = StravaUploadService.status(forWorkoutId: "w1", in: [ready])
        XCTAssertEqual(status.chipText, "On Strava")
        XCTAssertEqual(status.chipTone, .success)
        XCTAssertNil(status.actionTitle) // nothing to tap to re-upload
        XCTAssertEqual(status.activityURL, URL(string: "https://www.strava.com/activities/123456"))
    }

    func testExistingStateIsTreatedTheSameAsReady() {
        let status = StravaUploadService.status(forWorkoutId: "w1", in: [item(id: "w1", state: "existing")])
        XCTAssertEqual(status.chipText, "On Strava")
        XCTAssertEqual(status.chipTone, .success)
    }

    func testUploadingHasNoActionableButtonSoADoubleTapCannotStartASecondUpload() {
        let status = StravaUploadService.status(forWorkoutId: "w1", in: [item(id: "w1", state: "uploading")])
        XCTAssertEqual(status.chipText, "Uploading…")
        // Every call site gates its button on actionTitle != nil — nil here means the UI
        // has nothing left to double-tap while an upload for this workout is already in flight.
        XCTAssertNil(status.actionTitle)
        XCTAssertNil(status.activityURL)
    }

    func testProcessingAndUncertainShowACheckingStateWithNoAction() {
        for state in ["processing", "uncertain"] {
            let status = StravaUploadService.status(forWorkoutId: "w1", in: [item(id: "w1", state: state)])
            XCTAssertEqual(status.chipText, "Checking Strava…", "state: \(state)")
            XCTAssertNil(status.actionTitle, "state: \(state)")
        }
    }

    func testFailedShowsTheServerErrorAndARetryAction() {
        let failed = item(id: "w1", state: "failed", error: "Strava rate limit reached. Try again later.")
        let status = StravaUploadService.status(forWorkoutId: "w1", in: [failed])
        XCTAssertEqual(status.chipText, "Strava rate limit reached. Try again later.")
        XCTAssertEqual(status.chipTone, .strava)
        XCTAssertEqual(status.actionTitle, "Retry")
    }

    func testFailedWithNoErrorMessageFallsBackToAGenericLabel() {
        let failed = item(id: "w1", state: "failed", error: nil)
        let status = StravaUploadService.status(forWorkoutId: "w1", in: [failed])
        XCTAssertEqual(status.chipText, "Upload failed")
        XCTAssertEqual(status.actionTitle, "Retry")
    }

    func testBlockedOffersFixAndUploadInsteadOfAPlainUploadButton() {
        let blocked = item(id: "w1", state: "blocked", unmappedExercises: ["Cable fly"])
        let status = StravaUploadService.status(forWorkoutId: "w1", in: [blocked])
        XCTAssertEqual(status.chipText, "Needs exercise match")
        XCTAssertEqual(status.chipTone, .strava)
        XCTAssertEqual(status.actionTitle, "Fix & upload")
    }

    // MARK: - Helpers

    private func item(id: String, state: String, error: String? = nil, activityId: String? = nil, unmappedExercises: [String]? = nil) -> StravaQueueItem {
        StravaQueueItem(
            id: id, title: "Workout", startTime: "2026-12-01T10:00:00Z", state: state,
            error: error, activityId: activityId, unmappedExercises: unmappedExercises
        )
    }
}
