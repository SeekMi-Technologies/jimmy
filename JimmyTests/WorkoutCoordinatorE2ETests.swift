import AVFoundation
import CoreMotion
import XCTest
@testable import Jimmy

@MainActor
private final class SpyVoiceEngine: CoachVoiceProviding {
    var spokenCues: [String] = []
    func speak(_ text: String) {
        spokenCues.append(text)
    }
}

@MainActor
final class WorkoutCoordinatorE2ETests: XCTestCase {
    func testPlanAndSetWeightsAcceptDisplayedPlusAndLocalizedDigits() {
        XCTAssertEqual(SetLog.parseWeight("+5"), 5)
        XCTAssertEqual(SetLog.parseWeight(" +2,5 "), 2.5)
        XCTAssertEqual(SetLog.parseWeight("+٢٫٥"), 2.5)
        XCTAssertEqual(SetLog.parseWeight(""), 0)
        XCTAssertNil(SetLog.parseWeight("+"))
        XCTAssertNil(SetLog.parseWeight("++5"))
        XCTAssertNil(SetLog.parseWeight("-5"))
    }

    func testFullPhase1IntegrationCatalogStorageCoordinator50HzIMUAndHistoryExport() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jimmy_phase1_e2e_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let catalog = BundledExerciseCatalog(bundle: Bundle(for: BundledExerciseCatalog.self))
        let planStore = JSONWorkoutPlanStore(directory: tempDir.appendingPathComponent("data"))
        let historyStore = JSONWorkoutHistoryStore(directory: tempDir.appendingPathComponent("data"))
        let imuRecorder = IMURecorder(directory: tempDir.appendingPathComponent("imu"))
        let spyVoice = SpyVoiceEngine()

        let coordinator = WorkoutCoordinator(
            catalog: catalog,
            planStore: planStore,
            historyStore: historyStore,
            imuRecorder: imuRecorder,
            voiceEngine: spyVoice
        )
        coordinator.registerCommandRouter()

        // 1. Build a workout plan from the real bundled exercise catalog & persist it
        let weightedPullUp = try XCTUnwrap(catalog.search(query: "weighted pull-up", group: nil).first)
        let pushUp = try XCTUnwrap(catalog.search(query: "push-up", group: "Upper Push").first)
        let squat = try XCTUnwrap(catalog.search(query: "bodyweight squat", group: "Lower Body").first)

        let plan = WorkoutPlan(
            name: "Gym Integration Test",
            blocks: [
                ExerciseBlock(
                    exerciseName: weightedPullUp.name,
                    imuLabel: weightedPullUp.imuLabel,
                    sets: 2,
                    kind: .reps,
                    targetReps: 6,
                    loadKg: 15,
                    restSeconds: 45,
                    symbolName: weightedPullUp.symbolName
                ),
                ExerciseBlock(
                    exerciseName: pushUp.name,
                    imuLabel: pushUp.imuLabel,
                    sets: 1,
                    kind: .reps,
                    targetReps: 15,
                    restSeconds: 30,
                    symbolName: pushUp.symbolName
                ),
                ExerciseBlock(
                    exerciseName: squat.name,
                    imuLabel: squat.imuLabel,
                    sets: 1,
                    kind: .reps,
                    targetReps: 15,
                    restSeconds: 0,
                    symbolName: squat.symbolName
                )
            ]
        )
        coordinator.savePlan(plan)
        XCTAssertEqual(coordinator.plans.count, 1)

        // Start workout from the persisted plan
        coordinator.startWorkout(plan: coordinator.plans[0])
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        XCTAssertEqual(coordinator.snapshot.currentStep?.imuLabel, "weighted_pull_up")
        XCTAssertEqual(coordinator.snapshot.currentStep?.loadKg, 15)
        XCTAssertTrue(coordinator.isRecordingIMU)

        var clock = ProcessInfo.processInfo.systemUptime
        var fedSamples = 0
        func feed(_ script: MockGestureScript) {
            let snap = coordinator.snapshot
            let frames = HeadphoneMotionEngine.buildMockFrames(
                for: script,
                startTs: clock,
                dt: 1.0 / 50.0,
                label: snap.activeIMULabel,
                setIndex: snap.activeSetIndex
            )
            for frame in frames {
                if coordinator.isRecordingIMU { fedSamples += 1 }
                coordinator.handleIncomingIMUSample(frame)
            }
            clock = (frames.last?.ts ?? clock) + 1.0
        }

        // The initial ready state requires manual input.
        feed(.nod)
        XCTAssertEqual(coordinator.snapshot.phase, .ready, "Single nod must not accidentally start set")
        feed(.doubleTap)
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        coordinator.handlePrimaryAdvance()
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        XCTAssertEqual(coordinator.snapshot.activeSetIndex, 1)
        XCTAssertEqual(coordinator.snapshot.remainingSeconds, 0, "Reps set must not have a countdown")

        // A single nod cannot finish this set.
        feed(.nod)
        XCTAssertEqual(coordinator.snapshot.phase, .active, "Single nod during active set must NOT finish set")
        feed(.doubleTap)
        feed(.shake)
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        coordinator.handlePrimaryAdvance()
        XCTAssertEqual(coordinator.snapshot.phase, .rest)
        XCTAssertEqual(coordinator.snapshot.currentStep?.setIndex, 2)

        // Only an explicit App action can undo.
        feed(.shake)
        XCTAssertEqual(coordinator.snapshot.phase, .rest)
        coordinator.perform(.undo, expectedVersion: coordinator.version)
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        XCTAssertEqual(coordinator.snapshot.currentStep?.setIndex, 1)

        // 7. Complete Set 1 again immediately after undo -> Rest
        clock += 1.5
        feed(.doubleTap)
        coordinator.handlePrimaryAdvance()
        XCTAssertEqual(coordinator.snapshot.phase, .rest)

        // 9. Siri AddRestTimeIntent extends rest by +60s
        let addRestReply = try await AddRestTimeIntent(minutes: 1).perform()
        XCTAssertNotNil(addRestReply)
        XCTAssertGreaterThan(coordinator.snapshot.remainingSeconds, 90)

        // 10. AirPods removed -> Paused; duplicate reconnect callbacks speak "Resume workout?" only once
        coordinator.handlePause(reason: .headphonesRemoved, source: "AirPodsMotion")
        XCTAssertEqual(coordinator.snapshot.phase, .paused)
        let cuesBeforeReconnect = spyVoice.spokenCues.count
        coordinator.audioEngine.onHeadphonesConnected?("AirPods 4")
        coordinator.motionEngine.onConnectionChanged?(true)
        let resumePrompts = spyVoice.spokenCues.dropFirst(cuesBeforeReconnect).filter { $0 == CoachCueFormatter.resumePrompt() }
        XCTAssertEqual(resumePrompts.count, 1, "Duplicate AirPods reconnect callbacks must debounce resume prompt")

        // Resume manually.
        clock += 3.5
        feed(.doubleTap)
        coordinator.handlePrimaryAdvance()
        XCTAssertEqual(coordinator.snapshot.phase, .rest)

        // End rest manually without starting the next set.
        coordinator.handlePrimaryAdvance()
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        XCTAssertFalse(coordinator.snapshot.isExtraRestActive)
        XCTAssertEqual(coordinator.snapshot.currentStep?.setIndex, 2)
        XCTAssertEqual(coordinator.presentation.phase.primaryAction, .start)

        // 11. Siri SkipExerciseIntent skips Weighted Pull-Up Set 2 -> Push-Up Ready
        _ = try await SkipExerciseIntent().perform()
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        XCTAssertEqual(coordinator.snapshot.currentStep?.exerciseName, pushUp.name)

        // A free transition has no gesture prompt.
        clock += 1.0
        feed(.shake)
        XCTAssertEqual(coordinator.snapshot.currentStep?.exerciseName, pushUp.name)
        coordinator.perform(.skipSet, expectedVersion: coordinator.version)
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        XCTAssertEqual(coordinator.snapshot.currentStep?.exerciseName, squat.name)

        // Final completion saves once and ignores shake.
        clock += 1.0
        feed(.doubleTap)
        coordinator.handlePrimaryAdvance()
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        clock += 4.0
        feed(.doubleTap)
        coordinator.handlePrimaryAdvance()
        XCTAssertEqual(coordinator.snapshot.phase, .completed)
        feed(.shake)
        XCTAssertEqual(coordinator.snapshot.phase, .completed)
        XCTAssertNil(coordinator.presentation.phase.primaryAction)
        try await Task.sleep(for: .seconds(3.3))
        XCTAssertFalse(coordinator.isRecordingIMU)
        XCTAssertFalse(coordinator.audioEngine.isKeepAliveRunning)

        // 14. Verify persisted history & exported CSV/JSONL with label + set_index
        XCTAssertEqual(coordinator.history.count, 1)
        let summary = try XCTUnwrap(coordinator.history.first)
        XCTAssertEqual(summary.planName, "Gym Integration Test")
        XCTAssertEqual(summary.imuSampleCount, fedSamples)
        XCTAssertEqual(summary.droppedSampleCount, 0)

        let csvURL = try XCTUnwrap(coordinator.resolveIMUFileURL(fileName: summary.csvFileName))
        let jsonlURL = try XCTUnwrap(coordinator.resolveIMUFileURL(fileName: summary.jsonlFileName))

        let csvContent = try String(contentsOf: csvURL, encoding: .utf8)
        let csvLines = csvContent.split(separator: "\n")
        XCTAssertEqual(String(csvLines[0]), IMUSample.csvHeader)
        XCTAssertEqual(csvLines.count, fedSamples + 1)
        XCTAssertTrue(csvContent.contains(",weighted_pull_up,1"))
        XCTAssertTrue(csvContent.contains(",squat,1"))
        XCTAssertTrue(csvContent.contains(",rest,0"))
        XCTAssertTrue(csvContent.contains(",paused,0"))

        let jsonlLines = try String(contentsOf: jsonlURL, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(jsonlLines.count, fedSamples)
    }

    func testDoubleTapCannotStartOrFinishTimedSet() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jimmy-timed-e2e-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let coordinator = WorkoutCoordinator(
            catalog: BundledExerciseCatalog(bundle: Bundle(for: BundledExerciseCatalog.self)),
            planStore: JSONWorkoutPlanStore(directory: tempDir.appendingPathComponent("data")),
            historyStore: JSONWorkoutHistoryStore(directory: tempDir.appendingPathComponent("data")),
            imuRecorder: IMURecorder(directory: tempDir.appendingPathComponent("imu")),
            voiceEngine: SpyVoiceEngine()
        )

        let plank = ExerciseBlock(
            exerciseName: "Plank",
            imuLabel: "plank",
            sets: 1,
            kind: .timed,
            targetDuration: 45,
            restSeconds: 30,
            symbolName: "figure.core.training"
        )
        coordinator.startWorkout(name: "Timed Test", blocks: [plank])
        XCTAssertEqual(coordinator.snapshot.phase, .ready)

        // Double tap has no workout action.
        let start = ProcessInfo.processInfo.systemUptime
        for f in HeadphoneMotionEngine.buildMockFrames(for: .doubleTap, startTs: start) {
            coordinator.handleIncomingIMUSample(f)
        }
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        coordinator.handlePrimaryAdvance()
        XCTAssertEqual(coordinator.snapshot.phase, .active)

        for f in HeadphoneMotionEngine.buildMockFrames(for: .doubleTap, startTs: start + 1.0) {
            coordinator.handleIncomingIMUSample(f)
        }
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        _ = coordinator.handlePrimaryAdvance(source: "UI")
        XCTAssertEqual(coordinator.snapshot.phase, .completed)
        coordinator.stopWorkout(saveHistory: false)
    }

    func testBackgroundThreadAudioRenderAndMotionHandlerDoNotCrashMainActorAssertion() async throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let offlineEngine = AVAudioEngine()
        let sourceNode = AudioKeepAliveEngine.makeSilentSourceNode(format: format)
        offlineEngine.attach(sourceNode)
        offlineEngine.connect(sourceNode, to: offlineEngine.mainMixerNode, format: format)
        try offlineEngine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        try offlineEngine.start()

        let renderBuffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInteractive).async {
                do {
                    let status = try offlineEngine.renderOffline(512, to: renderBuffer)
                    if status == .error {
                        continuation.resume(throwing: NSError(domain: "AudioRender", code: 1))
                    } else {
                        continuation.resume()
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        offlineEngine.stop()

        let motionEngine = HeadphoneMotionEngine()
        let handler = HeadphoneMotionEngine.makeDeviceMotionHandler(owner: motionEngine)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInteractive).async {
                handler(nil, nil)
                continuation.resume()
            }
        }
    }
}
