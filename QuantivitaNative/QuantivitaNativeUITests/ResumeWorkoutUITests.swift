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
