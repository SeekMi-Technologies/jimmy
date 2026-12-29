import XCTest

@MainActor
final class JimmySimulatorE2EUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testFullSimulatorUIEndToEndPlanCreationMockAirPodsGesturesAndHistoryExport() throws {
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

        // Add Weighted Pull-Up (set to 1 set so E2E completes cleanly)
        app.buttons["Add Exercise"].tap()
        let searchField = app.searchFields.firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 3))
        searchField.tap()
        searchField.typeText("Weighted Pull-Up")
        let weightedPullUpRow = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Weighted Pull-Up")).firstMatch
        XCTAssertTrue(weightedPullUpRow.waitForExistence(timeout: 3))
        saveScreenshot(app: app, name: "02-exercise-library-search")
        weightedPullUpRow.tap()

        // Configure Weighted Pull-Up to 1 set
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

        // 4. Open Debug sheet on top of ActiveWorkoutView -> trigger 50Hz mock Double Tap -> ACTIVE
        app.buttons["Debug"].tap()
        let doubleTapButton = app.buttons["Double Tap"]
        XCTAssertTrue(doubleTapButton.waitForExistence(timeout: 3))
        doubleTapButton.tap()
        Thread.sleep(forTimeInterval: 1.4)
        app.navigationBars["Debug & Hardware"].buttons["Done"].tap()

        XCTAssertTrue(app.staticTexts["ACTIVE"].waitForExistence(timeout: 3))
        // Reps show the target.
        XCTAssertFalse(app.staticTexts["Time Remaining"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", " reps")).firstMatch.exists)
        saveScreenshot(app: app, name: "05-active-reps-no-countdown")

        // 5. Trigger Double Tap -> REST countdown immediately
        app.buttons["Debug"].tap()
        XCTAssertTrue(doubleTapButton.waitForExistence(timeout: 3))
        doubleTapButton.tap()
        Thread.sleep(forTimeInterval: 1.4)
        app.navigationBars["Debug & Hardware"].buttons["Done"].tap()

        XCTAssertTrue(app.staticTexts["REST"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Next · Weighted Pull-Up"].exists)
        saveScreenshot(app: app, name: "06-rest-countdown")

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

        // 8. Switch to History tab -> verify persisted session & CSV/JSONL export buttons
        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["Gym Pull & Squat"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Export CSV"].exists)
        XCTAssertTrue(app.buttons["Export JSONL"].exists)
        saveScreenshot(app: app, name: "08-history-export")
    }

    func testFullGestureCalibrationAndSandboxSimulatorE2E() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting-reset"]
        app.launch()

        // 1. Open Gesture Calibration from Plans toolbar
        let calButton = app.buttons["Gesture Calibration"]
        XCTAssertTrue(calButton.waitForExistence(timeout: 5))
        calButton.tap()

        let title = app.staticTexts["calibrationStepTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Right AirPod")
        app.buttons["Start"].tap()
        let doubleTapButton = app.buttons["Double Tap"]
        let badge = app.staticTexts["sandboxFeedbackBadge"]
        doubleTapButton.tap()
        XCTAssertTrue(app.staticTexts["sampleCount"].wait(for: \.label, toEqual: "50 samples", timeout: 4))
        app.buttons["Stop"].tap()
        expectation(for: NSPredicate(format: "label == %@", "Calibrated · Live Test"), evaluatedWith: title)
        waitForExpectations(timeout: 5)
        saveScreenshot(app: app, name: "09-calibration-sandbox-ready")

        doubleTapButton.tap()
        expectation(for: NSPredicate(format: "label == %@", "Double taps · 1"), evaluatedWith: badge)
        waitForExpectations(timeout: 4)
        app.buttons["Shake"].tap()
        expectation(for: NSPredicate(format: "label == %@", "Shake detected"), evaluatedWith: badge)
        waitForExpectations(timeout: 4)
        saveScreenshot(app: app, name: "10-calibration-sandbox-verified")

        // 6. Dismiss & reopen -> verify personalized calibration persisted
        app.buttons["Done"].tap()
        XCTAssertTrue(calButton.waitForExistence(timeout: 4))
        calButton.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 4))
        XCTAssertEqual(title.label, "Calibrated · Live Test")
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
