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
        XCTAssertTrue(app.staticTexts["Double-Nod to Start · Shake to Skip"].exists)
        saveScreenshot(app: app, name: "04-active-workout-ready")

        // 4. Open Debug sheet on top of ActiveWorkoutView -> trigger 50Hz mock Double Nod (Yes) -> ACTIVE
        app.buttons["Debug"].tap()
        let doubleNodButton = app.buttons["Double Nod (Yes)"]
        XCTAssertTrue(doubleNodButton.waitForExistence(timeout: 3))
        doubleNodButton.tap()
        Thread.sleep(forTimeInterval: 1.4)
        app.buttons["Done"].tap()

        XCTAssertTrue(app.staticTexts["ACTIVE"].waitForExistence(timeout: 3))
        // Reps set must show Elapsed, NOT a countdown
        XCTAssertFalse(app.staticTexts["Time Remaining"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Elapsed")).firstMatch.exists)
        saveScreenshot(app: app, name: "05-active-reps-no-countdown")

        // 5. Wait past 1.5s active guard -> trigger Double Nod (Yes) -> REST countdown immediately
        Thread.sleep(forTimeInterval: 1.8)
        app.buttons["Debug"].tap()
        XCTAssertTrue(doubleNodButton.waitForExistence(timeout: 3))
        doubleNodButton.tap()
        Thread.sleep(forTimeInterval: 1.4)
        app.buttons["Done"].tap()

        XCTAssertTrue(app.staticTexts["REST"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Rest Countdown"].exists)
        saveScreenshot(app: app, name: "06-rest-countdown")

        // 7. End Rest Early -> READY (Pull-Up Set 2/2) -> Start Set -> Complete Set -> free transition directly to Bodyweight Squat READY (no REST)
        let endRestEarly = app.buttons["End Rest Early"]
        XCTAssertTrue(endRestEarly.waitForExistence(timeout: 3))
        endRestEarly.tap()
        XCTAssertTrue(app.staticTexts["READY"].waitForExistence(timeout: 3))
        app.buttons["Start Set"].tap()
        XCTAssertTrue(app.staticTexts["ACTIVE"].waitForExistence(timeout: 3))
        app.buttons["Complete Set"].tap()

        // Free exercise transition: lands directly in Bodyweight Squat READY without Rest Countdown
        XCTAssertTrue(app.staticTexts["READY"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Bodyweight Squat"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Rest Countdown"].exists)

        app.buttons["Start Set"].tap()
        XCTAssertTrue(app.staticTexts["ACTIVE"].waitForExistence(timeout: 3))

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

        // 3. Step 2: 3 paced natural nods (wait past 0.45s still->nod buffer and 0.85s rep cooldown)
        Thread.sleep(forTimeInterval: 0.6)
        let nodButton = app.buttons["Nod"]
        for _ in 0..<3 {
            nodButton.tap()
            Thread.sleep(forTimeInterval: 1.8)
        }
        let shakeStepPredicate = NSPredicate(format: "label BEGINSWITH %@", "Shake Left & Right")
        expectation(for: shakeStepPredicate, evaluatedWith: title)
        waitForExpectations(timeout: 5)

        // 4. Step 3: Wait past 1.0s nod->shake buffer, then 3 paced natural shakes -> Calibrated Live Test sandbox
        Thread.sleep(forTimeInterval: 1.2)
        let shakeButton = app.buttons["Shake"]
        for _ in 0..<3 {
            shakeButton.tap()
            Thread.sleep(forTimeInterval: 1.7)
        }
        let sandboxPredicate = NSPredicate(format: "label == %@", "Calibrated · Live Test")
        expectation(for: sandboxPredicate, evaluatedWith: title)
        waitForExpectations(timeout: 5)
        saveScreenshot(app: app, name: "09-calibration-sandbox-ready")

        // 5. Step 4: Verify live sandbox Double Nod and Shake
        let doubleNodButton = app.buttons["Double Nod"]
        XCTAssertTrue(doubleNodButton.waitForExistence(timeout: 3))
        doubleNodButton.tap()
        let badge = app.staticTexts["sandboxFeedbackBadge"]
        XCTAssertTrue(badge.waitForExistence(timeout: 4))
        XCTAssertTrue(badge.label.contains("DOUBLE NOD"))

        Thread.sleep(forTimeInterval: 1.0)
        shakeButton.tap()
        let shakeBadgePredicate = NSPredicate(format: "label CONTAINS %@", "SHAKE")
        expectation(for: shakeBadgePredicate, evaluatedWith: badge)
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
