import XCTest

/// Covers the resume-workout redesign (docs/design/resume/PROMPT.md): the Today
/// "in progress" card, the cross-tab/cross-mode resume bar, and discard's confirmation.
/// Seeded via AppModel's -uiTestingActiveWorkout fixture (an already-running "Push day"
/// workout with one logged set), which writes through ActiveWorkoutSession's own persisted
/// snapshot — the same path a real app-restart-mid-workout takes — rather than a parallel
/// test-only shortcut.
final class ResumeWorkoutUITests: XCTestCase {
    func testResumeFromAnotherTabReturnsToTheSameWorkoutAndSets() {
        let app = XCUIApplication()
        app.launchArguments.append("-uiTestingActiveWorkout")
        app.launch()

        // The seeded workout is active, so the app opens straight into it (RDTrainingTabs'
        // onAppear auto-push) rather than Today.
        XCTAssertTrue(app.staticTexts["Bench press"].waitForExistence(timeout: 5))

        app.buttons["Back to Today"].tap()
        XCTAssertTrue(app.staticTexts["Push day"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Resume workout"].exists)
        // Start workout/Repeat last are replaced by the in-progress card while a workout runs.
        XCTAssertFalse(app.buttons["Start workout"].exists)

        app.buttons["Log"].tap()
        let resumeBar = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Resume workout in progress")).firstMatch
        XCTAssertTrue(resumeBar.waitForExistence(timeout: 3))
        let barScreenshot = XCTAttachment(screenshot: app.screenshot())
        barScreenshot.name = "Resume bar on Log tab"; barScreenshot.lifetime = .keepAlways; add(barScreenshot)

        resumeBar.tap()
        // Back on the same workout, with the same exercise and set still there.
        XCTAssertTrue(app.staticTexts["Bench press"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.textFields.matching(NSPredicate(format: "value == %@", "60")).firstMatch.exists)
        XCTAssertTrue(app.textFields.matching(NSPredicate(format: "value == %@", "8")).firstMatch.exists)
    }

    func testResumeBarAlsoShowsInHealthMode() {
        let app = XCUIApplication()
        app.launchArguments.append("-uiTestingActiveWorkout")
        app.launch()

        XCTAssertTrue(app.buttons["Back to Today"].waitForExistence(timeout: 5))
        app.buttons["Back to Today"].tap()

        app.buttons["Health"].tap() // RDModeToggle
        let resumeBar = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Resume workout in progress")).firstMatch
        XCTAssertTrue(resumeBar.waitForExistence(timeout: 3))

        resumeBar.tap()
        // Resuming from Health mode switches back to Training and lands on the workout.
        XCTAssertTrue(app.staticTexts["Bench press"].waitForExistence(timeout: 3))
    }

    func testDiscardAsksForConfirmationAndCancellingKeepsTheWorkoutRunning() {
        let app = XCUIApplication()
        app.launchArguments.append("-uiTestingActiveWorkout")
        app.launch()

        XCTAssertTrue(app.buttons["Back to Today"].waitForExistence(timeout: 5))
        app.buttons["Back to Today"].tap()
        XCTAssertTrue(app.buttons["Discard…"].waitForExistence(timeout: 3))

        app.buttons["Discard…"].tap()
        XCTAssertTrue(app.staticTexts["Discard this workout?"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Logged sets will be deleted."].exists)

        // Presented here as a popover (this device/OS renders confirmationDialog that way
        // for a regular-width scene) — no separate "Cancel" row; tapping outside dismisses
        // it without confirming, same as Cancel would.
        app.otherElements["PopoverDismissRegion"].tap()
        // Cancelling leaves the workout exactly as it was — still active, card still shown.
        XCTAssertTrue(app.staticTexts["Push day"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Resume workout"].exists)
    }
}

/// Covers the Strava-upload consolidation (docs/design/resume/PROMPT.md): the same workout
/// must show the same status everywhere, and every per-workout button opens the same Upload
/// screen rather than each screen rolling its own wording. Seeded via
/// -uiTestingStravaStatusConsistency, which was the real bug this fixes — Detail used to say
/// "Not uploaded" while every other screen said "Not on Strava" for the identical workout.
final class StravaStatusConsistencyUITests: XCTestCase {
    func testUploadFromLogCardShowsTheSameStatusOnDetailAndTrainingLog() {
        let app = XCUIApplication()
        app.launchArguments.append("-uiTestingStravaStatusConsistency")
        app.launch()

        // Health > Log: the card shows "Not on Strava" with an Upload button.
        app.buttons["Log"].tap()
        XCTAssertTrue(app.staticTexts["Not on Strava"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Upload"].exists)

        app.buttons["Upload"].tap()
        XCTAssertTrue(app.navigationBars["Upload to Strava"].waitForExistence(timeout: 3))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Upload to Strava screen from log card"; screenshot.lifetime = .keepAlways; add(screenshot)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Detail: same wording ("Not on Strava"), not the old screen-specific "Not uploaded".
        app.staticTexts["Push day"].tap()
        XCTAssertTrue(app.staticTexts["Not on Strava"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Not uploaded"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Training > Log: same workout, same status text again.
        app.buttons["Health"].tap()
        app.buttons["Training"].tap()
        app.buttons["Log"].tap()
        XCTAssertTrue(app.staticTexts["Not on Strava"].waitForExistence(timeout: 3))
    }
}
