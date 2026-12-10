import XCTest

/// Covers the Merge-activities rework (docs/design/resume/PROMPT.md point 2/3): the screen
/// starts empty unless opened from a specific workout, every row is removable, "Merge N
/// activities" only enables once the selection is valid, and a merged workout displays once,
/// not as two originals plus a copy. Seeded via -uiTestingMergeFlow, which seeds the already-
/// merged scenario as its end state rather than performing a live merge — that call needs a
/// signed-in account, which no UI-testing fixture in this app has.
final class RDMergeFlowUITests: XCTestCase {
    /// Taps the hittable (frontmost) static text matching `label` — needed here because the
    /// same workout's title can legitimately exist twice in the tree at once: once on the Log
    /// screen underneath, non-hittable, and once in the sheet on top. Plain `.firstMatch`
    /// doesn't reliably pick the front one.
    private func tapFrontmostStaticText(_ label: String, in app: XCUIApplication, timeout: TimeInterval = 3) {
        let deadline = Date().addingTimeInterval(timeout)
        let query = app.staticTexts.matching(NSPredicate(format: "label == %@", label))
        while Date() < deadline {
            if let hittable = query.allElementsBoundByIndex.first(where: { $0.isHittable }) {
                hittable.tap()
                return
            }
        }
        XCTFail("No hittable static text with label '\(label)'")
    }

    func testMergeFromLogStartsEmptyThenAddRemoveReEnablesTheButton() {
        let app = XCUIApplication()
        app.launchArguments.append("-uiTestingMergeFlow")
        app.launch()

        app.buttons["Log"].tap()
        XCTAssertTrue(app.staticTexts["Morning Run A"].waitForExistence(timeout: 5))

        app.buttons["Strava sync center"].tap()
        XCTAssertTrue(app.staticTexts["Merge activities"].waitForExistence(timeout: 3))
        app.staticTexts["Merge activities"].tap()

        // Opened generically (not from a candidate or a workout) — starts empty. Matched by
        // the exact "Merge N activities" pattern, since the Sync center's own "Merge
        // activities" settings row (now behind this sheet) also starts with "Merge ".
        XCTAssertTrue(app.staticTexts["Add the activities you want to join together"].waitForExistence(timeout: 3))
        let mergeButton = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Merge [0-9]+ activities")).firstMatch
        XCTAssertTrue(mergeButton.waitForExistence(timeout: 3))
        XCTAssertFalse(mergeButton.isEnabled)
        XCTAssertTrue(app.staticTexts["Add at least 2 activities"].exists)

        // Add 2 activities. .firstMatch avoids ambiguity with the same workout's row still
        // existing (non-hittable, behind this sheet) on the Log screen underneath.
        app.buttons["+ Add activity"].tap()
        XCTAssertTrue(app.staticTexts["Morning Run A"].firstMatch.waitForExistence(timeout: 3))
        tapFrontmostStaticText("Morning Run A", in: app)
        tapFrontmostStaticText("Morning Run B", in: app)
        app.buttons["Add 2"].tap()

        XCTAssertTrue(app.staticTexts["Morning Run B"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(mergeButton.isEnabled, "2 same-type, non-overlapping activities should enable Merge")

        // Remove one — back below 2, button disables again. (Not asserting that "Morning Run
        // B" stops existing anywhere: its own card is still on the Log screen underneath,
        // unaffected by removal from this merge — the button's own "Merge 1 activities"
        // label is the reliable proof that only one remains selected.)
        app.buttons["Remove Morning Run B"].tap()
        let afterRemoval = expectation(for: NSPredicate(format: "label == %@", "Merge 1 activities"), evaluatedWith: mergeButton)
        wait(for: [afterRemoval], timeout: 3)
        XCTAssertFalse(mergeButton.isEnabled)
        XCTAssertTrue(app.staticTexts["Add at least 2 activities"].waitForExistence(timeout: 3))

        // Add it back — re-enables.
        app.buttons["Add another activity"].tap()
        XCTAssertTrue(app.staticTexts["Morning Run B"].firstMatch.waitForExistence(timeout: 3))
        tapFrontmostStaticText("Morning Run B", in: app)
        app.buttons["Add 1"].tap()
        XCTAssertTrue(app.staticTexts["Morning Run B"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(mergeButton.isEnabled)
    }

    func testMergeFromWorkoutDetailOnlyHoldsThatWorkout() {
        let app = XCUIApplication()
        app.launchArguments.append("-uiTestingMergeFlow")
        app.launch()

        app.buttons["Log"].tap()
        XCTAssertTrue(app.staticTexts["Morning Run A"].waitForExistence(timeout: 5))
        app.staticTexts["Morning Run A"].tap()

        XCTAssertTrue(app.buttons["Merge with previous or next activity"].waitForExistence(timeout: 3))
        app.buttons["Merge with previous or next activity"].tap()

        // Only the workout this was opened from — no guessed partner (proved by the button
        // reading "Merge 1 activities", not 2 — "Morning Run B" still exists as its own card
        // on the Log screen underneath, so that alone wouldn't prove anything), no empty state.
        XCTAssertTrue(app.staticTexts["Morning Run A"].firstMatch.waitForExistence(timeout: 3))
        let mergeButton = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Merge [0-9]+ activities")).firstMatch
        XCTAssertTrue(mergeButton.waitForExistence(timeout: 3))
        XCTAssertEqual(mergeButton.label, "Merge 1 activities")
        XCTAssertFalse(app.staticTexts["Add the activities you want to join together"].exists)

        // Still removable, even though it's the one the screen was opened from.
        app.buttons["Remove Morning Run A"].tap()
        XCTAssertTrue(app.staticTexts["Add the activities you want to join together"].waitForExistence(timeout: 3))
    }

    func testAnAlreadyMergedWorkoutShowsOnceNotAsTwoOriginalsPlusACopy() {
        let app = XCUIApplication()
        app.launchArguments.append("-uiTestingMergeFlow")
        app.launch()

        app.buttons["Log"].tap()
        XCTAssertTrue(app.staticTexts["Evening Run C"].waitForExistence(timeout: 5))

        // The merged result shows exactly once...
        let rows = app.staticTexts.matching(NSPredicate(format: "label == %@", "Evening Run C"))
        XCTAssertEqual(rows.count, 1)
        // ...and neither original (C or D) is still shown as its own row.
        XCTAssertFalse(app.staticTexts["Evening Run D"].exists)
    }
}
