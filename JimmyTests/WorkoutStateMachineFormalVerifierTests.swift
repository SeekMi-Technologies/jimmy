import Foundation
import XCTest
@testable import Jimmy

@MainActor
private final class SpyLiveActivityClient: LiveActivityClient {
    var onLog: ((String) -> Void)?
    private(set) var isActive: Bool = false
    private(set) var startCalls: [(title: String, state: JimmyActivityAttributes.ContentState)] = []
    private(set) var updateCalls: [JimmyActivityAttributes.ContentState] = []
    private(set) var endAllCallCount: Int = 0

    var latestState: JimmyActivityAttributes.ContentState? {
        updateCalls.last ?? startCalls.last?.state
    }

    func start(with state: JimmyActivityAttributes.ContentState, title: String) {
        isActive = true
        startCalls.append((title, state))
    }

    func update(with state: JimmyActivityAttributes.ContentState) {
        updateCalls.append(state)
    }

    func endAll() {
        isActive = false
        endAllCallCount += 1
    }
}

/// Exhaustive BFS Model Checker + Live-Activity Lock-Step Verifier for WorkoutStateMachine and WorkoutCoordinator.
final class WorkoutStateMachineFormalVerifierTests: XCTestCase {

    private struct AbstractStateKey: Hashable {
        let phase: WorkoutPhase
        let stepIndex: Int
        let isExtraRest: Bool
        let canUndo: Bool
        let pauseReason: PauseReason?
        let hasRemaining: Bool
    }

    private enum Action: CaseIterable {
        case triggerStart
        case completeActiveSet
        case undoWithinWindow
        case undoAfterWindow
        case skipSet
        case skipExercise
        case addRest60
        case pauseManual
        case pauseHeadphones
        case resume
        case tickShort     // +5s
        case tickLong      // +200s (guarantees timed/rest expiry)
    }

    private struct ReplayNode {
        let actions: [Action]
    }

    private func makeVerificationBlocks() -> [ExerciseBlock] {
        [
            // Timed block with 2 sets -> exercises timed countdown, inter-set rest, and free transition
            ExerciseBlock(
                exerciseName: "Jump Rope (Single-Under)",
                imuLabel: "jump_rope_single",
                sets: 2,
                kind: .timed,
                targetDuration: 30,
                restSeconds: 45
            ),
            // Reps block with 2 sets -> exercises rep active, inter-set rest, extra rest, undo, skip set
            ExerciseBlock(
                exerciseName: "Pull-Up",
                imuLabel: "pull_up",
                sets: 2,
                kind: .reps,
                targetReps: 6,
                restSeconds: 60
            )
        ]
    }

    private func replay(_ actions: [Action], blocks: [ExerciseBlock]) -> (WorkoutStateMachine, Date, [StateMachineEvent]) {
        let sm = WorkoutStateMachine()
        var now = Date(timeIntervalSince1970: 1_700_000_000)
        var lastEvents = sm.startWorkout(blocks: blocks, now: now)
        for action in actions {
            switch action {
            case .triggerStart:
                now = now.addingTimeInterval(1)
                lastEvents = sm.triggerStart(now: now)
            case .completeActiveSet:
                now = now.addingTimeInterval(2)
                lastEvents = sm.completeActiveSet(now: now)
            case .undoWithinWindow:
                now = now.addingTimeInterval(2)
                lastEvents = sm.undoRecentCompletion(now: now)
            case .undoAfterWindow:
                now = now.addingTimeInterval(10)
                lastEvents = sm.undoRecentCompletion(now: now)
            case .skipSet:
                now = now.addingTimeInterval(1)
                lastEvents = sm.skipCurrentSet(now: now)
            case .skipExercise:
                now = now.addingTimeInterval(1)
                lastEvents = sm.skipCurrentExercise(now: now)
            case .addRest60:
                now = now.addingTimeInterval(1)
                lastEvents = sm.addRestTime(seconds: 60, now: now)
            case .pauseManual:
                now = now.addingTimeInterval(1)
                lastEvents = sm.pause(reason: .manual, now: now)
            case .pauseHeadphones:
                now = now.addingTimeInterval(1)
                lastEvents = sm.pause(reason: .headphonesRemoved, now: now)
            case .resume:
                now = now.addingTimeInterval(2)
                lastEvents = sm.resume(now: now)
            case .tickShort:
                now = now.addingTimeInterval(5)
                lastEvents = sm.tick(now: now)
            case .tickLong:
                now = now.addingTimeInterval(200)
                lastEvents = sm.tick(now: now)
            }
        }
        return (sm, now, lastEvents)
    }

    private func abstractKey(sm: WorkoutStateMachine, now: Date) -> AbstractStateKey {
        let snap = sm.snapshot(now: now)
        return AbstractStateKey(
            phase: snap.phase,
            stepIndex: sm.stepIndex,
            isExtraRest: snap.isExtraRestActive,
            canUndo: snap.canUndoCompletion,
            pauseReason: snap.pauseReason,
            hasRemaining: snap.remainingSeconds > 0
        )
    }

    /// Exhaustively explores the entire reachable state graph of WorkoutStateMachine via BFS
    /// and asserts 10 formal safety & liveness invariants on every single reachable state and transition.
    func testExhaustiveBFSModelCheckerVerifiesAllStateInvariantsAndDeadlockFreedom() {
        let blocks = makeVerificationBlocks()
        var visited = Set<AbstractStateKey>()
        var queue: [ReplayNode] = [ReplayNode(actions: [])]
        var adjacency: [AbstractStateKey: Set<AbstractStateKey>] = [:]
        var transitionsChecked = 0

        let (initialSM, initialNow, _) = replay([], blocks: blocks)
        let initialKey = abstractKey(sm: initialSM, now: initialNow)
        visited.insert(initialKey)

        while !queue.isEmpty {
            let node = queue.removeFirst()
            let (beforeSM, beforeNow, _) = replay(node.actions, blocks: blocks)
            let beforeSnap = beforeSM.snapshot(now: beforeNow)
            let beforeKey = abstractKey(sm: beforeSM, now: beforeNow)

            // Safety Invariants on EVERY reachable state:
            // I1: Idle never occurs for non-empty workout
            XCTAssertNotEqual(beforeSnap.phase, .idle)
            // I2: Extra Rest is ONLY valid in .ready (or frozen in .paused from .ready) and NEVER on initial step 0
            if beforeSnap.isExtraRestActive {
                XCTAssertTrue(
                    beforeSnap.phase == .ready || beforeSnap.phase == .paused,
                    "Extra Rest active outside .ready/.paused (was \(beforeSnap.phase))"
                )
                XCTAssertGreaterThan(beforeSM.stepIndex, 0, "Extra Rest active on initial first set")
            } else {
                XCTAssertEqual(beforeSnap.extraRestSeconds, 0, "Non-zero extraRestSeconds while inactive")
            }
            // I3: PauseReason present iff phase == .paused
            XCTAssertEqual(beforeSnap.pauseReason != nil, beforeSnap.phase == .paused)
            // I4: Timers are always non-negative
            XCTAssertGreaterThanOrEqual(beforeSnap.remainingSeconds, 0)
            XCTAssertGreaterThanOrEqual(beforeSnap.elapsedSeconds, 0)
            XCTAssertGreaterThanOrEqual(beforeSnap.extraRestSeconds, 0)

            for action in Action.allCases {
                let nextActions = node.actions + [action]
                let (afterSM, afterNow, events) = replay(nextActions, blocks: blocks)
                let afterSnap = afterSM.snapshot(now: afterNow)
                let afterKey = abstractKey(sm: afterSM, now: afterNow)
                transitionsChecked += 1

                adjacency[beforeKey, default: []].insert(afterKey)

                // Transition Invariants:
                // T1: End Rest Early (triggerStart from .rest) ALWAYS enters .ready (never .active) and emits .restFinished
                if beforeSnap.phase == .rest && action == .triggerStart {
                    XCTAssertEqual(afterSnap.phase, .ready, "End Rest Early must enter .ready")
                    XCTAssertFalse(afterSnap.isExtraRestActive, "End Rest Early must not activate Extra Rest")
                    if case .restFinished = events.first {} else {
                        XCTFail("End Rest Early must emit .restFinished pre-set prompt")
                    }
                }

                // T2: Completing last set of an exercise block when another block follows -> FREE transition (.ready, no REST, no Extra Rest)
                if beforeSnap.phase == .active,
                   action == .completeActiveSet,
                   let prevStep = beforeSnap.currentStep,
                   beforeSM.stepIndex + 1 < beforeSM.steps.count {
                    let nextStep = beforeSM.steps[beforeSM.stepIndex + 1]
                    if nextStep.blockID != prevStep.blockID {
                        XCTAssertEqual(afterSnap.phase, .ready, "Exercise change must enter free .ready without countdown")
                        XCTAssertFalse(afterSnap.isExtraRestActive, "Exercise change must not start Extra Rest")
                    } else if prevStep.restSeconds > 0 {
                        XCTAssertEqual(afterSnap.phase, .rest, "Same-exercise set completion must enter .rest")
                    }
                }

                // T3: Skip Set ALWAYS advances stepIndex by exactly 1 (or completes on final step)
                if (beforeSnap.phase == .ready || beforeSnap.phase == .active || beforeSnap.phase == .rest),
                   action == .skipSet {
                    if beforeSM.stepIndex + 1 < beforeSM.steps.count {
                        XCTAssertEqual(afterSM.stepIndex, beforeSM.stepIndex + 1)
                        XCTAssertEqual(afterSnap.phase, .ready)
                        XCTAssertFalse(afterSnap.isExtraRestActive)
                    } else {
                        XCTAssertEqual(afterSnap.phase, .completed)
                    }
                }

                // T4: Undo after 8s window is ALWAYS a strict no-op
                if action == .undoAfterWindow {
                    XCTAssertTrue(events.isEmpty, "Undo after 8s must be a strict no-op")
                }

                // T5: Pause -> Resume preserves phase & extraRest flag
                if (beforeSnap.phase == .ready || beforeSnap.phase == .active || beforeSnap.phase == .rest),
                   action == .pauseManual {
                    XCTAssertEqual(afterSnap.phase, .paused)
                    var resumeNow = afterNow.addingTimeInterval(3)
                    let resumeEvents = afterSM.resume(now: resumeNow)
                    XCTAssertFalse(resumeEvents.isEmpty)
                    let resumedSnap = afterSM.snapshot(now: resumeNow)
                    XCTAssertEqual(resumedSnap.phase, beforeSnap.phase)
                    XCTAssertEqual(resumedSnap.isExtraRestActive, beforeSnap.isExtraRestActive)
                    resumeNow = resumeNow.addingTimeInterval(0)
                    _ = resumeNow
                }

                if !visited.contains(afterKey) {
                    visited.insert(afterKey)
                    queue.append(ReplayNode(actions: nextActions))
                }
            }
        }

        // Liveness Invariant (Deadlock Freedom): EVERY reachable state can reach .completed
        let completedStates = visited.filter { $0.phase == .completed }
        XCTAssertFalse(completedStates.isEmpty, "Model must be able to reach .completed")

        // Reverse BFS from .completed states
        var reverseAdj: [AbstractStateKey: Set<AbstractStateKey>] = [:]
        for (src, dsts) in adjacency {
            for dst in dsts {
                reverseAdj[dst, default: []].insert(src)
            }
        }
        var canComplete = Set(completedStates)
        var revQueue = Array(completedStates)
        while !revQueue.isEmpty {
            let cur = revQueue.removeFirst()
            for prev in reverseAdj[cur] ?? [] where !canComplete.contains(prev) {
                canComplete.insert(prev)
                revQueue.append(prev)
            }
        }
        XCTAssertEqual(canComplete.count, visited.count, "Deadlock detected: some reachable states cannot reach .completed")
        XCTAssertGreaterThan(visited.count, 30, "Expected rich reachable state space")
        XCTAssertGreaterThan(transitionsChecked, 300, "Expected hundreds of exhaustively verified transitions")
    }

    /// Verifies the Live Activity Lock-Step Bijection Invariant through WorkoutCoordinator + SpyLiveActivityClient:
    /// After EVERY transition (Start, Double-Nod READY->ACTIVE, Double-Nod ACTIVE->REST, Shake Undo REST->ACTIVE,
    /// Complete->REST->Extra Rest, End Rest Early->READY, Skip Set, Exercise Change->Free READY, Pause/Resume),
    /// Dynamic Island / Lock Screen ContentState MUST strictly match App state with valid Apple-native timer intervals.
    @MainActor
    func testCoordinatorLiveActivityLockStepSyncAcrossEveryTransition() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jimmy-la-sync-\(UUID().uuidString)", isDirectory: true)
        let spyLA = SpyLiveActivityClient()
        let coordinator = WorkoutCoordinator(
            catalog: BundledExerciseCatalog(bundle: Bundle(for: BundledExerciseCatalog.self)),
            planStore: JSONWorkoutPlanStore(directory: tempDir.appendingPathComponent("data")),
            historyStore: JSONWorkoutHistoryStore(directory: tempDir.appendingPathComponent("data")),
            calibrationStore: JSONGestureCalibrationStore(directory: tempDir.appendingPathComponent("data")),
            imuRecorder: IMURecorder(directory: tempDir.appendingPathComponent("imu")),
            liveActivity: spyLA,
            voiceEngine: SilentSpyVoice()
        )
        defer {
            coordinator.stopWorkout(saveHistory: false)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let blocks = [
            ExerciseBlock(exerciseName: "Push-Up", imuLabel: "push_up", sets: 2, kind: .reps, targetReps: 20, restSeconds: 30),
            ExerciseBlock(exerciseName: "Bodyweight Squat", imuLabel: "squat", sets: 2, kind: .reps, targetReps: 12, restSeconds: 30)
        ]

        // 1. Start workout -> Live Activity starts in READY (no Extra Rest, no timer)
        coordinator.startWorkout(name: "Sync Test", blocks: blocks)
        XCTAssertEqual(spyLA.latestState?.phase, .ready)
        XCTAssertEqual(spyLA.latestState?.exerciseName, "Push-Up")
        XCTAssertEqual(spyLA.latestState?.setBadge, "Set 1/2")
        XCTAssertEqual(spyLA.latestState?.isExtraRest, false)
        XCTAssertNil(spyLA.latestState?.timerStartDate)

        // 2. Double-Nod / Start Set -> Live Activity MUST immediately switch to ACTIVE with native elapsed timer
        _ = coordinator.handlePrimaryAdvance(source: "DoubleNod")
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        XCTAssertEqual(spyLA.latestState?.phase, .active, "Dynamic Island must not stay stuck in READY after Double-Nod")
        XCTAssertEqual(spyLA.latestState?.isCountdown, false)
        XCTAssertNotNil(spyLA.latestState?.timerStartDate, "Rep-based ACTIVE set must have native elapsed timer")
        XCTAssertNotNil(spyLA.latestState?.timerEndDate)

        // 3. Complete Set 1/2 -> Live Activity MUST switch to REST with native countdown timer
        _ = coordinator.handlePrimaryAdvance(source: "DoubleNod")
        XCTAssertEqual(coordinator.snapshot.phase, .rest)
        XCTAssertEqual(spyLA.latestState?.phase, .rest)
        XCTAssertEqual(spyLA.latestState?.setBadge, "Set 2/2")
        XCTAssertEqual(spyLA.latestState?.isCountdown, true)
        XCTAssertNotNil(spyLA.latestState?.timerStartDate)
        XCTAssertNotNil(spyLA.latestState?.timerEndDate)

        // 4. Undo (Shake) from REST -> Live Activity MUST immediately revert to ACTIVE Set 1/2!
        coordinator.handleUndoCompletion(source: "ShakeUndo")
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        XCTAssertEqual(spyLA.latestState?.phase, .active, "Dynamic Island must immediately revert to ACTIVE on Undo")
        XCTAssertEqual(spyLA.latestState?.setBadge, "Set 1/2")
        XCTAssertEqual(spyLA.latestState?.isCountdown, false)
        XCTAssertNotNil(spyLA.latestState?.timerStartDate)

        // 5. Complete Set 1/2 again -> End Rest Early -> Live Activity MUST enter READY (Set 2/2, no Extra Rest)
        _ = coordinator.handlePrimaryAdvance(source: "DoubleNod")
        XCTAssertEqual(spyLA.latestState?.phase, .rest)
        _ = coordinator.handlePrimaryAdvance(source: "UI")
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        XCTAssertEqual(spyLA.latestState?.phase, .ready)
        XCTAssertEqual(spyLA.latestState?.setBadge, "Set 2/2")
        XCTAssertEqual(spyLA.latestState?.isExtraRest, false)

        // 6. Start Set 2/2 -> Complete Set 2/2 -> Free exercise transition to Bodyweight Squat READY
        _ = coordinator.handlePrimaryAdvance(source: "DoubleNod")
        XCTAssertEqual(spyLA.latestState?.phase, .active)
        _ = coordinator.handlePrimaryAdvance(source: "DoubleNod")
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        XCTAssertEqual(spyLA.latestState?.phase, .ready)
        XCTAssertEqual(spyLA.latestState?.exerciseName, "Bodyweight Squat")
        XCTAssertEqual(spyLA.latestState?.setBadge, "Set 1/2")
        XCTAssertEqual(spyLA.latestState?.isExtraRest, false)
        XCTAssertNil(spyLA.latestState?.timerStartDate)

        // 7. Skip Set -> Bodyweight Squat Set 2/2 READY
        _ = coordinator.handleSkipSet(source: "UI")
        XCTAssertEqual(spyLA.latestState?.phase, .ready)
        XCTAssertEqual(spyLA.latestState?.exerciseName, "Bodyweight Squat")
        XCTAssertEqual(spyLA.latestState?.setBadge, "Set 2/2")

        // 8. Pause & Resume -> Live Activity reflects .paused and then restores .ready
        coordinator.handlePause(reason: .manual, source: "UI")
        XCTAssertEqual(spyLA.latestState?.phase, .paused)
        XCTAssertEqual(spyLA.latestState?.pauseReason, .manual)
        _ = coordinator.handlePrimaryAdvance(source: "DoubleNod")
        XCTAssertEqual(spyLA.latestState?.phase, .ready)
        XCTAssertNil(spyLA.latestState?.pauseReason)
    }

    /// Verifies that CalibrationSessionEngine.restart() resets oversized thresholds back to default baseline.
    func testCalibrationRestartClearsPreviousOversizedProfile() {
        let oversized = GestureCalibrationProfile(
            nodAxis: Vec3(x: 1, y: 0, z: 0),
            shakeAxis: Vec3(x: 0, y: 0, z: 1),
            nodPeakThreshold: 3.8,
            shakePeakThreshold: 4.5,
            nodMaxCrossAxis: 1.5,
            shakeMaxCrossAxis: 1.8,
            baselineNoiseFloor: 0.2,
            isPersonalized: true
        )
        let engine = CalibrationSessionEngine(initialProfile: oversized)
        XCTAssertEqual(engine.activeProfile.nodPeakThreshold, 3.8, accuracy: 0.001)

        _ = engine.restart()
        XCTAssertFalse(engine.activeProfile.isPersonalized)
        XCTAssertEqual(engine.activeProfile.nodPeakThreshold, GestureCalibrationProfile.defaultAirPods4.nodPeakThreshold, accuracy: 0.001)
        XCTAssertEqual(engine.activeProfile.shakePeakThreshold, GestureCalibrationProfile.defaultAirPods4.shakePeakThreshold, accuracy: 0.001)
    }
}

private final class SilentSpyVoice: CoachVoiceProviding {
    func speak(_ text: String) {}
    func stop() {}
}
