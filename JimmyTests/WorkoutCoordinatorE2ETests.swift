import AVFoundation
import XCTest
@testable import Jimmy

@MainActor
final class WorkoutCoordinatorE2ETests: XCTestCase {
    func testFullHandsFreeWorkoutLifecycleWithSimulatedAirPodsIMUAndSiriIntents() async throws {
        let coordinator = WorkoutCoordinator()
        defer { coordinator.stopWorkout() }

        let blocks = [
            ExerciseBlock(exerciseName: "引体向上", imuLabel: "pull_up", sets: 2, kind: .reps, targetReps: 8, restSeconds: 30, transitionRestSeconds: 45),
            ExerciseBlock(exerciseName: "俯卧撑", imuLabel: "push_up", sets: 1, kind: .reps, targetReps: 15, restSeconds: 0)
        ]

        coordinator.startDemoWorkout(blocks: blocks)
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        XCTAssertEqual(coordinator.snapshot.currentStep?.exerciseName, "引体向上")
        XCTAssertTrue(coordinator.isRecordingIMU)
        XCTAssertTrue(coordinator.snapshot.isInResponseWindow)

        var clock: Double = 1.0
        func feed(_ script: MockGestureScript) {
            let frames = HeadphoneMotionEngine.buildMockFrames(for: script, startTs: clock)
            for frame in frames {
                let labeled = IMUSample(
                    ts: frame.ts,
                    pitch: frame.pitch,
                    roll: frame.roll,
                    yaw: frame.yaw,
                    rx: frame.rx,
                    ry: frame.ry,
                    rz: frame.rz,
                    gx: frame.gx,
                    gy: frame.gy,
                    gz: frame.gz,
                    ax: frame.ax,
                    ay: frame.ay,
                    az: frame.az,
                    label: coordinator.snapshot.activeIMULabel
                )
                coordinator.handleIncomingIMUSample(labeled)
                clock = frame.ts + (1.0 / 60.0)
            }
            clock += 1.0
        }

        // 1. Single nod inside Ready window starts set 1
        feed(.singleNod)
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        XCTAssertEqual(coordinator.snapshot.activeIMULabel, "pull_up")

        // 2. Rhythmic music-vibe head bobbing during Active set must NOT complete set
        feed(.musicVibe)
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        XCTAssertEqual(coordinator.snapshot.currentStep?.setIndex, 1)

        // Pause past vibe lookback window after stopping head-bobbing before deliberate double-nod
        clock += 3.2

        // 3. Deliberate double-nod completes set 1 -> enters Rest (30s)
        feed(.doubleNod)
        XCTAssertEqual(coordinator.snapshot.phase, .rest)
        XCTAssertEqual(coordinator.snapshot.currentStep?.setIndex, 2)
        XCTAssertTrue(coordinator.snapshot.canUndoCompletion)

        // 4. Shake within 3s undo window restores set 1 Active
        feed(.shake)
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        XCTAssertEqual(coordinator.snapshot.currentStep?.setIndex, 1)

        // 5. Complete set 1 again via double-nod, then extend rest via Siri AppIntent router
        feed(.doubleNod)
        XCTAssertEqual(coordinator.snapshot.phase, .rest)
        let beforeExtend = coordinator.snapshot.remainingSeconds
        let siriAddReply = JimmyCommandRouter.onAddRestSeconds?(60)
        XCTAssertNotNil(siriAddReply)
        XCTAssertGreaterThanOrEqual(coordinator.snapshot.remainingSeconds, beforeExtend + 58)

        // 6. Simulate AirPods removal -> Paused, then resume via single nod after opening response window
        coordinator.handlePause(reason: .headphonesRemoved, source: "E2E")
        XCTAssertEqual(coordinator.snapshot.phase, .paused)
        XCTAssertEqual(coordinator.snapshot.pauseReason, .headphonesRemoved)
        _ = coordinator.stateMachine.openResponseWindow(now: Date())
        feed(.singleNod)
        XCTAssertEqual(coordinator.snapshot.phase, .rest)

        // 7. Skip remaining Pull-up sets via Siri AppIntent router -> jumps to Push-ups
        let siriSkipReply = JimmyCommandRouter.onSkipExercise?()
        XCTAssertNotNil(siriSkipReply)
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        XCTAssertEqual(coordinator.snapshot.currentStep?.exerciseName, "俯卧撑")

        // 8. Start final set via single nod; immediate double-nod inside 3.5s guard must be ignored,
        //    then after 4s of working out double-nod completes -> undo within 3s keeps recording alive
        feed(.singleNod)
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        feed(.doubleNod)
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        clock += 4.0
        feed(.doubleNod)
        XCTAssertEqual(coordinator.snapshot.phase, .completed)
        XCTAssertTrue(coordinator.isRecordingIMU, "IMU recording must stay alive during the 3s final-set undo window")

        feed(.shake)
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        XCTAssertTrue(coordinator.isRecordingIMU)

        // 9. Complete final set and verify full teardown & exported CSV/JSONL integrity
        feed(.doubleNod)
        XCTAssertEqual(coordinator.snapshot.phase, .completed)
        try await Task.sleep(for: .seconds(WorkoutStateMachine.undoWindowDuration + 0.5))

        XCTAssertFalse(coordinator.isRecordingIMU)
        XCTAssertFalse(coordinator.audioEngine.isKeepAliveRunning)

        let files = try XCTUnwrap(coordinator.lastExportedFiles)
        XCTAssertGreaterThan(files.sampleCount, 100)
        XCTAssertEqual(files.droppedSampleCount, 0)
        XCTAssertNil(files.writeErrorMessage)

        let csvContent = try String(contentsOf: files.csvURL, encoding: .utf8)
        XCTAssertTrue(csvContent.contains("pull_up"))
        XCTAssertTrue(csvContent.contains("push_up"))
        XCTAssertTrue(csvContent.contains("rest"))

        let jsonlLines = try String(contentsOf: files.jsonlURL, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(jsonlLines.count, files.sampleCount)
    }

    /// Regression test for Swift 6 `@MainActor` isolation crashes on real iPhone hardware:
    /// both CoreAudio's `AVAudioSourceNode` render block and CoreMotion's `DeviceMotionHandler`
    /// are invoked on background threads and must NOT assert MainActor queue isolation.
    func testBackgroundThreadAudioRenderAndMotionHandlerDoNotCrashMainActorAssertion() async throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let engine = AVAudioEngine()
        let sourceNode = AudioKeepAliveEngine.makeSilentSourceNode(format: format)
        engine.attach(sourceNode)
        engine.connect(sourceNode, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        try engine.start()

        let renderedSilence: Bool = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInteractive).async {
                do {
                    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 256) else {
                        continuation.resume(returning: false)
                        return
                    }
                    let status = try engine.renderOffline(256, to: buffer)
                    let channel = buffer.floatChannelData?[0]
                    let allZero = (0..<Int(buffer.frameLength)).allSatisfy { channel?[$0] == 0 }
                    continuation.resume(returning: status == .success && allZero)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        engine.stop()
        XCTAssertTrue(renderedSilence)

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
