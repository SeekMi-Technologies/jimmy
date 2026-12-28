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
        decrementSets.tap()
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
        XCTAssertTrue(app.staticTexts["Nod to Start · Shake to Skip"].exists)
        saveScreenshot(app: app, name: "04-active-workout-ready")

        // 4. Open Debug sheet on top of ActiveWorkoutView -> trigger 50Hz mock Nod (Yes) -> ACTIVE
        app.buttons["Debug"].tap()
        let nodButton = app.buttons["Nod (Yes)"]
        XCTAssertTrue(nodButton.waitForExistence(timeout: 3))
        nodButton.tap()
        // Wait ~1.2s for 50Hz mock nod (0.88s) to stream and confirm isolated nod
        Thread.sleep(forTimeInterval: 1.5)
        app.buttons["Done"].tap()

        XCTAssertTrue(app.staticTexts["ACTIVE"].waitForExistence(timeout: 3))
        // Reps set must show Elapsed, NOT a countdown
        XCTAssertFalse(app.staticTexts["Time Remaining"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Elapsed")).firstMatch.exists)
        saveScreenshot(app: app, name: "05-active-reps-no-countdown")

        // 5. Wait past 3.5s active guard -> trigger Music Vibe (Bob) -> MUST remain ACTIVE
        Thread.sleep(forTimeInterval: 3.8)
        app.buttons["Debug"].tap()
        let vibeButton = app.buttons["Music Vibe (Bob)"]
        XCTAssertTrue(vibeButton.waitForExistence(timeout: 3))
        vibeButton.tap()
        Thread.sleep(forTimeInterval: 2.8)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["ACTIVE"].exists, "Rhythmic music bobbing must not complete set")

        // 6. Wait for 3s lookback to clear -> trigger isolated Nod (Yes) -> REST countdown
        Thread.sleep(forTimeInterval: 3.3)
        app.buttons["Debug"].tap()
        XCTAssertTrue(nodButton.waitForExistence(timeout: 3))
        nodButton.tap()
        Thread.sleep(forTimeInterval: 1.4)
        app.buttons["Done"].tap()

        XCTAssertTrue(app.staticTexts["REST"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Rest Countdown"].exists)
        saveScreenshot(app: app, name: "06-rest-countdown")

        // 7. Complete remaining flow: Start Next Set Early -> Bodyweight Squat ACTIVE -> Complete Set -> Done
        let startEarly = app.buttons["Start Next Set Early"]
        XCTAssertTrue(startEarly.waitForExistence(timeout: 3))
        startEarly.tap()
        XCTAssertTrue(app.staticTexts["Bodyweight Squat"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["ACTIVE"].exists)

        app.buttons["Complete Set"].tap()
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
        XCTAssertEqual(title.label, "Keep Head Still")

        // 2. Step 1: 2s Stillness via Simulator Mock IMU
        app.buttons["Still 2s"].tap()
        let nodStepPredicate = NSPredicate(format: "label BEGINSWITH %@", "Nod Naturally")
        expectation(for: nodStepPredicate, evaluatedWith: title)
        waitForExpectations(timeout: 6)

        // 3. Step 2: 3 natural nods
        let nodButton = app.buttons["Nod"]
        for _ in 0..<3 {
            nodButton.tap()
            Thread.sleep(forTimeInterval: 1.35)
        }
        let shakeStepPredicate = NSPredicate(format: "label BEGINSWITH %@", "Shake Left & Right")
        expectation(for: shakeStepPredicate, evaluatedWith: title)
        waitForExpectations(timeout: 5)

        // 4. Step 3: 3 natural shakes -> enters Calibrated Live Test sandbox
        let shakeButton = app.buttons["Shake"]
        for _ in 0..<3 {
            shakeButton.tap()
            Thread.sleep(forTimeInterval: 1.0)
        }
        let sandboxPredicate = NSPredicate(format: "label == %@", "Calibrated · Live Test")
        expectation(for: sandboxPredicate, evaluatedWith: title)
        waitForExpectations(timeout: 5)
        saveScreenshot(app: app, name: "09-calibration-sandbox-ready")

        // 5. Step 4: Verify live sandbox Nod, Shake, and Music Bobbing rejection
        nodButton.tap()
        let badge = app.staticTexts["sandboxFeedbackBadge"]
        XCTAssertTrue(badge.waitForExistence(timeout: 4))
        XCTAssertTrue(badge.label.contains("NOD"))

        Thread.sleep(forTimeInterval: 0.8)
        shakeButton.tap()
        let shakeBadgePred = NSPredicate(format: "label CONTAINS %@", "SHAKE")
        expectation(for: shakeBadgePred, evaluatedWith: badge)
        waitForExpectations(timeout: 4)

        Thread.sleep(forTimeInterval: 0.8)
        app.buttons["Bob"].tap()
        let bobBadgePred = NSPredicate(format: "label CONTAINS %@", "IGNORED")
        expectation(for: bobBadgePred, evaluatedWith: badge)
        waitForExpectations(timeout: 5)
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
