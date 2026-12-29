import XCTest

@MainActor
final class JimmySimulatorE2EUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testPlanCreationManualWorkoutCorrectionsAndHistoryExport() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting-reset"]
        app.launch()

        // 1. Verify empty Plans screen (no preloaded demo plan)
        XCTAssertTrue(app.staticTexts["No Workout Plans"].waitForExistence(timeout: 5))
        saveScreenshot(app: app, name: "01-empty-plans")

        // 2. Create a new plan from the bundled 903-exercise library
        app.buttons["New Plan"].firstMatch.tap()
        let nameField = app.textFields["e.g. Upper Pull & Jump Rope"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 3))
        nameField.tap()
        nameField.typeText("Gym Pull & Squat")

        // Add Weighted Pull-Up.
        app.buttons["Add Exercise"].tap()
        let searchField = app.searchFields.firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 3))
        searchField.tap()
        searchField.typeText("Weighted Pull-Up")
        let weightedPullUpRow = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Weighted Pull-Up")).firstMatch
        XCTAssertTrue(weightedPullUpRow.waitForExistence(timeout: 3))
        saveScreenshot(app: app, name: "02-exercise-library-search")
        weightedPullUpRow.tap()

        // Configure Weighted Pull-Up to 2 sets.
        let addedPullUp = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Weighted Pull-Up")).firstMatch
        XCTAssertTrue(addedPullUp.waitForExistence(timeout: 3))
        addedPullUp.tap()
        let decrementSets = app.steppers.firstMatch.buttons["Decrement"]
        XCTAssertTrue(decrementSets.waitForExistence(timeout: 3))
        // Leave Weighted Pull-Up at 2 sets so Set 1->2 tests REST countdown & End Rest Early,
        // and Set 2->Bodyweight Squat tests free exercise transition (no rest countdown).
        decrementSets.tap()
        app.buttons["Done"].tap()

        // Add Bodyweight Squat (set to 1 set)
        app.buttons["Add Exercise"].tap()
        XCTAssertTrue(searchField.waitForExistence(timeout: 3))
        searchField.tap()
        searchField.typeText("Bodyweight Squat")
        let squatRow = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Bodyweight Squat")).firstMatch
        XCTAssertTrue(squatRow.waitForExistence(timeout: 3))
        squatRow.tap()

        let addedSquat = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Bodyweight Squat")).firstMatch
        XCTAssertTrue(addedSquat.waitForExistence(timeout: 3))
        addedSquat.tap()
        XCTAssertTrue(decrementSets.waitForExistence(timeout: 3))
        decrementSets.tap()
        decrementSets.tap()
        app.buttons["Done"].tap()

        // Save plan and verify it appears on Plans list
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Gym Pull & Squat"].waitForExistence(timeout: 3))
        saveScreenshot(app: app, name: "03-saved-plan")

        // 3. Start Workout -> verify READY state on Weighted Pull-Up
        app.buttons["Start Workout"].tap()
        XCTAssertTrue(app.staticTexts["READY"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Weighted Pull-Up"].exists)
        saveScreenshot(app: app, name: "04-active-workout-ready")

        app.buttons["Start"].tap()
        XCTAssertTrue(app.staticTexts["ACTIVE"].waitForExistence(timeout: 3))
        // Reps show the target.
        XCTAssertFalse(app.staticTexts["Time Remaining"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", " reps")).firstMatch.exists)
        saveScreenshot(app: app, name: "05-active-reps-no-countdown")

        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["REST"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Next · Weighted Pull-Up"].exists)
        saveScreenshot(app: app, name: "06-rest-countdown")

        app.buttons["+1 min"].tap()
        app.buttons["Edit last set"].tap()
        XCTAssertTrue(decrementSets.waitForExistence(timeout: 4))
        decrementSets.tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["REST"].waitForExistence(timeout: 3))

        // 7. End Rest Early -> READY (Pull-Up Set 2/2) -> Start Set -> Complete Set -> free transition directly to Bodyweight Squat READY (no REST)
        let endRestEarly = app.buttons["End Rest"]
        XCTAssertTrue(endRestEarly.waitForExistence(timeout: 3))
        endRestEarly.tap()
        XCTAssertTrue(app.staticTexts["READY"].waitForExistence(timeout: 3))
        app.buttons["Start"].tap()
        XCTAssertTrue(app.staticTexts["ACTIVE"].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()

        // Free exercise transition: lands directly in Bodyweight Squat READY without Rest Countdown
        XCTAssertTrue(app.staticTexts["READY"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Bodyweight Squat"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["REST"].exists)

        app.buttons["Start"].tap()
        XCTAssertTrue(app.staticTexts["ACTIVE"].waitForExistence(timeout: 3))

        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Workout Complete"].waitForExistence(timeout: 3))
        saveScreenshot(app: app, name: "07-workout-complete")

        app.buttons["Done"].tap()

        XCTAssertTrue(app.buttons["Session"].waitForExistence(timeout: 5))
        app.buttons["Session"].tap()
        XCTAssertTrue(app.buttons["Correct set 2"].waitForExistence(timeout: 3))
        app.swipeUp()
        app.buttons["Session options"].tap()
        XCTAssertTrue(app.buttons["Export CSV"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Export JSONL"].exists)
        saveScreenshot(app: app, name: "08-history-export")
        app.terminate()
    }

    func testInvalidWeightBlocksSwipeUntilCorrected() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting-reset"]
        app.launch()
        app.buttons["More"].tap()
        app.buttons["Home Test"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Push-Up")).firstMatch.tap()

        let weight = app.textFields["Bodyweight"]
        XCTAssertTrue(weight.waitForExistence(timeout: 3))
        weight.tap()
        weight.typeText("2..")
        let bar = app.navigationBars["Configure Set"]
        func dragSheetDown() {
            let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
            start.press(forDuration: 0.1, thenDragTo: bottom)
        }
        XCTAssertFalse(bar.buttons["Done"].isEnabled)
        dragSheetDown()
        // The first drag can just collapse the keyboard-expanded sheet.
        dragSheetDown()
        XCTAssertTrue(bar.exists)

        weight.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        weight.typeText(XCUIKeyboardKey.delete.rawValue + "5")
        XCTAssertEqual(weight.value as? String, "2.5")
        XCTAssertTrue(bar.buttons["Done"].isEnabled)
        dragSheetDown()
        if bar.exists { dragSheetDown() }
        XCTAssertTrue(bar.waitForNonExistence(timeout: 3))
    }

    func testCopyPlanToAnotherDayKeepsOriginalAfterRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting-reset"]
        app.launch()
        app.buttons["More"].tap()
        app.buttons["Home Test"].tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Home Test"].waitForExistence(timeout: 4))
        app.buttons["Next week"].tap()
        XCTAssertFalse(app.buttons["Start Workout"].exists)
        app.buttons["Choose a Plan"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Home Test")).firstMatch.tap()
        let name = app.textFields["e.g. Upper Pull & Jump Rope"]
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        name.tap()
        name.typeText(" Copy")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Home Test Copy"].waitForExistence(timeout: 4))
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.staticTexts["Home Test"].waitForExistence(timeout: 5))
        app.buttons["Next week"].tap()
        XCTAssertTrue(app.staticTexts["Home Test Copy"].waitForExistence(timeout: 4))
    }

    func testMonthNavigationAndReturnToToday() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting-reset"]
        app.launch()
        let calendar = app.buttons["Calendar"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 5))
        calendar.tap()
        let month = calendar.label
        app.buttons["Previous month"].tap()
        XCTAssertNotEqual(calendar.label, month)
        saveScreenshot(app: app, name: "09-month")
        app.buttons["Next month"].tap()
        XCTAssertEqual(calendar.label, month)
    }

    private func saveScreenshot(app: XCUIApplication, name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let outURL = URL(fileURLWithPath: "/tmp/jimmy-ui-e2e-\(name).png")
        try? screenshot.pngRepresentation.write(to: outURL)
    }
}
