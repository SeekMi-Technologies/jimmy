import XCTest
@testable import Jimmy

final class CatalogAndStorageTests: XCTestCase {
    func testBundledCatalogLoadsOpenSourceExercisesAndKeyVariants() {
        let catalog = BundledExerciseCatalog(bundle: Bundle(for: BundledExerciseCatalog.self))
        XCTAssertGreaterThanOrEqual(catalog.allExercises.count, 500, "Bundled free-exercise-db catalog should load")
        XCTAssertFalse(catalog.groups.isEmpty)

        let weightedPullUp = catalog.search(query: "weighted pull", group: nil)
        XCTAssertTrue(weightedPullUp.contains { $0.imuLabel == "weighted_pull_up" })

        let bodyweightPullUp = catalog.search(query: "pull-up bodyweight", group: "Upper Pull")
        XCTAssertTrue(bodyweightPullUp.contains { $0.imuLabel == "pull_up" })

        let doubleUnder = catalog.search(query: "double-under", group: "Cardio")
        XCTAssertTrue(doubleUnder.contains { $0.imuLabel == "jump_rope_double" && $0.defaultKind == .timed })

        let squats = catalog.search(query: "squat", group: "Lower Body")
        XCTAssertFalse(squats.isEmpty)

        for item in catalog.allExercises {
            XCTAssertFalse(item.id.isEmpty)
            XCTAssertFalse(item.name.isEmpty)
            XCTAssertFalse(item.imuLabel.isEmpty)
            XCTAssertFalse(item.symbolName.isEmpty)
        }
    }

    func testNormalizeIMULabelProducesStableSnakeCase() {
        XCTAssertEqual(BundledExerciseCatalog.normalizeIMULabel("Weighted Pull-Up (+15kg)"), "weighted_pull_up_15kg")
        XCTAssertEqual(BundledExerciseCatalog.normalizeIMULabel("  Jump   Rope!! "), "jump_rope")
        XCTAssertEqual(BundledExerciseCatalog.normalizeIMULabel("   "), "custom_exercise")
    }

    func testPlanStorePersistsCRUDAndReloadsAcrossInstances() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jimmy_plan_store_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store1 = JSONWorkoutPlanStore(directory: tempDir)
        XCTAssertTrue(try store1.loadPlans().isEmpty)

        let planA = WorkoutPlan(
            name: "Gym Data Session",
            blocks: [
                ExerciseBlock(
                    exerciseName: "Jump Rope (Single-Under)",
                    imuLabel: "jump_rope_single",
                    sets: 2,
                    kind: .timed,
                    targetDuration: 90,
                    restSeconds: 60,
                    symbolName: "figure.jumprope"
                ),
                ExerciseBlock(
                    exerciseName: "Weighted Pull-Up",
                    imuLabel: "weighted_pull_up",
                    sets: 4,
                    kind: .reps,
                    targetReps: 6,
                    loadKg: 15,
                    restSeconds: 120
                )
            ]
        )
        try store1.save(planA)

        // Update existing plan in place
        var editedA = planA
        editedA.name = "Gym Data Session v2"
        editedA.blocks[1].loadKg = 17.5
        try store1.save(editedA)

        let planB = WorkoutPlan(
            name: "Quick Push",
            blocks: [
                ExerciseBlock(exerciseName: "Push-Up", imuLabel: "push_up", sets: 3, kind: .reps, targetReps: 15, restSeconds: 60)
            ]
        )
        try store1.save(planB)

        // Reload from a fresh store instance pointing to the same disk directory
        let store2 = JSONWorkoutPlanStore(directory: tempDir)
        let loaded = try store2.loadPlans()
        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded.first?.id, planB.id)
        let reloadedA = try XCTUnwrap(loaded.first { $0.id == planA.id })
        XCTAssertEqual(reloadedA.name, "Gym Data Session v2")
        XCTAssertEqual(reloadedA.blocks.count, 2)
        XCTAssertEqual(reloadedA.blocks[1].loadKg, 17.5)
        XCTAssertEqual(reloadedA.totalSets, 6)

        try store2.delete(id: planB.id)
        XCTAssertEqual(try store2.loadPlans().map(\.id), [planA.id])
    }

    func testHistoryStoreOrdersNewestFirstAndDeletesCleanly() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jimmy_history_store_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = JSONWorkoutHistoryStore(directory: tempDir)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let older = WorkoutSessionSummary(
            planName: "Morning",
            startedAt: t0,
            endedAt: t0.addingTimeInterval(1200),
            completedSets: 8,
            totalSets: 8,
            exercises: ["Pull-Up (Bodyweight)", "Push-Up"],
            imuSampleCount: 60_000,
            csvFileName: "older.csv",
            jsonlFileName: "older.jsonl"
        )
        let newer = WorkoutSessionSummary(
            planName: "Afternoon",
            startedAt: t0.addingTimeInterval(3600),
            endedAt: t0.addingTimeInterval(5400),
            completedSets: 10,
            totalSets: 10,
            exercises: ["Weighted Pull-Up", "Bodyweight Squat"],
            imuSampleCount: 90_000,
            csvFileName: "newer.csv",
            jsonlFileName: "newer.jsonl"
        )

        try store.append(older)
        try store.append(newer)

        let reloaded = try JSONWorkoutHistoryStore(directory: tempDir).loadSessions()
        XCTAssertEqual(reloaded.map(\.id), [newer.id, older.id])
        XCTAssertEqual(reloaded.first?.durationSeconds, 1800)

        try store.delete(id: newer.id)
        XCTAssertEqual(try store.loadSessions().map(\.id), [older.id])
    }
}
