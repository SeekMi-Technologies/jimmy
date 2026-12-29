import ActivityKit
import Foundation
import HealthKit
import UIKit
import XCTest
@testable import Jimmy

@MainActor
private final class SpyLiveActivityClient: LiveActivityClient {
    var onLog: ((String) -> Void)?
    private(set) var isActive: Bool = false
    private(set) var startCalls: [(title: String, state: JimmyActivityAttributes.ContentState, source: WorkoutStartSource)] = []
    private(set) var updateCalls: [JimmyActivityAttributes.ContentState] = []
    private(set) var endAllCallCount: Int = 0

    var latestState: JimmyActivityAttributes.ContentState? {
        updateCalls.last ?? startCalls.last?.state
    }

    func start(with state: JimmyActivityAttributes.ContentState, title: String, source: WorkoutStartSource) {
        isActive = true
        startCalls.append((title, state, source))
    }

    func update(with state: JimmyActivityAttributes.ContentState) {
        updateCalls.append(state)
    }

    func flush() async {}

    func reconcile(with state: JimmyActivityAttributes.ContentState) {
        update(with: state)
    }

    func endAll() -> Task<Void, Never>? {
        isActive = false
        endAllCallCount += 1
        return nil
    }
}

@MainActor
private final class SpyWorkoutSession: WorkoutSessionControlling {
    func verify(id: UUID, timeline: WorkoutTimeline) async throws -> HealthSaveStatus {
        saved[id] == timeline ? .verified : .missing
    }
    var onStatus: ((WorkoutSessionStatus) -> Void)?
    var events: [WorkoutSessionStatus] = []
    func start() { events.append(.starting) }
    func setPaused(_ paused: Bool) { events.append(paused ? .paused : .running) }
    func reconcile() {}
    func end() { events.append(.idle) }
    var saved: [UUID: WorkoutTimeline] = [:]
    var saveCalls = 0
    var failSave = false
    func save(id: UUID, timeline: WorkoutTimeline) async throws -> HealthSaveStatus {
        saveCalls += 1
        if failSave { throw CocoaError(.fileWriteUnknown) }
        saved[id] = timeline
        return .saved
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
        case undo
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
            case .undo:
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

                // T4: The App exposes manual undo exactly when it can restore a set.
                if action == .undo {
                    XCTAssertEqual(!events.isEmpty, beforeSnap.canUndoCompletion)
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
    /// After EVERY transition (Start, READY->ACTIVE, ACTIVE->REST, Manual Undo REST->ACTIVE,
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

        // 2. Start Set -> ACTIVE with reps
        _ = coordinator.handlePrimaryAdvance()
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        XCTAssertEqual(spyLA.latestState?.phase, .active, "Dynamic Island must not stay stuck in READY after Start")
        XCTAssertEqual(spyLA.latestState?.isCountdown, false)
        XCTAssertEqual(spyLA.latestState?.metric, "20 reps")
        XCTAssertNil(spyLA.latestState?.timerStartDate)
        XCTAssertNil(spyLA.latestState?.timerEndDate)

        // 3. Complete Set 1/2 -> Live Activity MUST switch to REST with native countdown timer
        _ = coordinator.handlePrimaryAdvance()
        XCTAssertEqual(coordinator.snapshot.phase, .rest)
        XCTAssertEqual(spyLA.latestState?.phase, .rest)
        XCTAssertEqual(spyLA.latestState?.setBadge, "Set 2/2")
        XCTAssertEqual(spyLA.latestState?.isCountdown, true)
        XCTAssertNotNil(spyLA.latestState?.timerStartDate)
        XCTAssertNotNil(spyLA.latestState?.timerEndDate)

        // 4. Manual undo from REST restores the first set.
        coordinator.perform(.undo, expectedVersion: coordinator.version)
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        XCTAssertEqual(spyLA.latestState?.phase, .active, "Dynamic Island must immediately revert to ACTIVE on Undo")
        XCTAssertEqual(spyLA.latestState?.setBadge, "Set 1/2")
        XCTAssertEqual(spyLA.latestState?.isCountdown, false)
        XCTAssertNil(spyLA.latestState?.timerStartDate)

        // 5. Complete Set 1/2 again -> End Rest Early -> Live Activity MUST enter READY (Set 2/2, no Extra Rest)
        _ = coordinator.handlePrimaryAdvance()
        XCTAssertEqual(spyLA.latestState?.phase, .rest)
        _ = coordinator.handlePrimaryAdvance(source: "UI")
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        XCTAssertEqual(spyLA.latestState?.phase, .ready)
        XCTAssertEqual(spyLA.latestState?.setBadge, "Set 2/2")
        XCTAssertEqual(spyLA.latestState?.isExtraRest, false)

        // 6. Start Set 2/2 -> Complete Set 2/2 -> Free exercise transition to Bodyweight Squat READY
        _ = coordinator.handlePrimaryAdvance()
        XCTAssertEqual(spyLA.latestState?.phase, .active)
        _ = coordinator.handlePrimaryAdvance()
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        XCTAssertEqual(spyLA.latestState?.phase, .ready)
        XCTAssertEqual(spyLA.latestState?.exerciseName, "Bodyweight Squat")
        XCTAssertEqual(spyLA.latestState?.setBadge, "Set 1/2")
        XCTAssertEqual(spyLA.latestState?.isExtraRest, false)
        XCTAssertNil(spyLA.latestState?.timerStartDate)

        // 7. Skip Set -> Bodyweight Squat Set 2/2 READY
        coordinator.perform(.skipSet, expectedVersion: coordinator.version)
        XCTAssertEqual(spyLA.latestState?.phase, .ready)
        XCTAssertEqual(spyLA.latestState?.exerciseName, "Bodyweight Squat")
        XCTAssertEqual(spyLA.latestState?.setBadge, "Set 2/2")

        // 8. Pause & Resume -> Live Activity reflects .paused and then restores .ready
        coordinator.handlePause(reason: .manual, source: "UI")
        XCTAssertEqual(spyLA.latestState?.phase, .paused)
        XCTAssertEqual(spyLA.latestState?.pauseReason, .manual)
        _ = coordinator.handlePrimaryAdvance()
        XCTAssertEqual(spyLA.latestState?.phase, .ready)
        XCTAssertNil(spyLA.latestState?.pauseReason)
    }

    @MainActor
    func testCardCommandsAreBoundToOneTransitionAndOneWorkout() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let spy = SpyLiveActivityClient()
        let coordinator = WorkoutCoordinator(
            planStore: JSONWorkoutPlanStore(directory: directory),
            historyStore: JSONWorkoutHistoryStore(directory: directory),
            calibrationStore: JSONGestureCalibrationStore(directory: directory),
            imuRecorder: IMURecorder(directory: directory),
            liveActivity: spy, voiceEngine: SilentSpyVoice()
        )
        defer {
            coordinator.stopWorkout(saveHistory: false)
            try? FileManager.default.removeItem(at: directory)
        }
        var plan = WorkoutPlan.homeTest
        plan.scheduledDate = Date()
        coordinator.savePlan(plan)
        var future = WorkoutPlan.dormTest
        future.scheduledDate = Calendar.current.date(byAdding: .day, value: 1, to: Date())
        coordinator.savePlan(future)
        _ = try await AdvanceWorkoutIntent().perform()
        XCTAssertEqual(coordinator.activePlanName, plan.name)
        XCTAssertEqual(spy.startCalls.last?.source, .liveActivityIntent)
        coordinator.stopWorkout(saveHistory: false)
        coordinator.startWorkout(plan: plan)
        XCTAssertEqual(spy.startCalls.last?.source, .app)
        let first = coordinator.version
        let start = WorkoutCardIntent(.start, version: first)
        _ = try await start.perform()
        _ = try await start.perform()
        XCTAssertEqual(coordinator.snapshot.phase, .active)
        let done = WorkoutCardIntent(.complete, version: coordinator.version)
        _ = try await done.perform()
        _ = try await done.perform()
        XCTAssertEqual(coordinator.snapshot.phase, .rest)
        let restVersion = coordinator.version
        let end = WorkoutCardIntent(.endRest, version: restVersion)
        _ = try await end.perform()
        _ = try await end.perform()
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        XCTAssertEqual(coordinator.snapshot.currentStep?.setIndex, 2)
        XCTAssertFalse(coordinator.presentation.canAddRest)
        XCTAssertEqual(spy.latestState, coordinator.presentation)

        coordinator.stopWorkout(saveHistory: false)
        coordinator.startWorkout(plan: plan)
        _ = try await start.perform()
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        XCTAssertNotEqual(coordinator.version, first)
        XCTAssertEqual(spy.latestState, coordinator.presentation)

        // A shake spanning the rest boundary must not skip the next set.
        coordinator.perform(.start, expectedVersion: coordinator.version)
        coordinator.perform(.complete, expectedVersion: coordinator.version)
        let shake = HeadphoneMotionEngine.buildMockFrames(for: .shake, startTs: ProcessInfo.processInfo.systemUptime)
        for sample in shake.prefix(11) { coordinator.motionEngine.onSample?(sample) }
        coordinator.perform(.endRest, expectedVersion: coordinator.version)
        for sample in shake.dropFirst(11) { coordinator.motionEngine.onSample?(sample) }
        XCTAssertEqual(coordinator.snapshot.currentStep?.setIndex, 2)
        XCTAssertEqual(spy.latestState, coordinator.presentation)

        // A late Done catches up both timers but cannot also start the next set.
        coordinator.perform(.skipExercise, expectedVersion: coordinator.version)
        let now = Date()
        coordinator.perform(.start, expectedVersion: coordinator.version, now: now)
        let timed = coordinator.version
        XCTAssertEqual(spy.latestState?.timerEndDate, now.addingTimeInterval(15))
        coordinator.perform(.complete, expectedVersion: timed, now: now.addingTimeInterval(15))
        XCTAssertEqual(coordinator.snapshot.phase, .rest)
        XCTAssertEqual(spy.latestState?.timerEndDate, now.addingTimeInterval(25))
        let delayed = now.addingTimeInterval(32)
        coordinator.perform(.endRest, expectedVersion: coordinator.version, now: delayed)
        XCTAssertEqual(coordinator.snapshot.phase, .ready)
        XCTAssertEqual(coordinator.snapshot.extraRestSeconds, 7)
        XCTAssertEqual(spy.latestState?.timerStartDate, now.addingTimeInterval(25))
        XCTAssertEqual(spy.latestState, coordinator.presentation)
    }

    @MainActor
    func testHandsFreeWorkoutUsesOneSessionAndReconcilesTheLatestSet() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = SpyWorkoutSession()
        let card = SpyLiveActivityClient()
        let coordinator = WorkoutCoordinator(
            planStore: JSONWorkoutPlanStore(directory: directory),
            historyStore: JSONWorkoutHistoryStore(directory: directory),
            calibrationStore: JSONGestureCalibrationStore(directory: directory),
            imuRecorder: IMURecorder(directory: directory),
            liveActivity: card, workoutSession: session, voiceEngine: SilentSpyVoice()
        )
        defer {
            coordinator.stopWorkout(saveHistory: false)
            try? FileManager.default.removeItem(at: directory)
        }
        var ts = ProcessInfo.processInfo.systemUptime + 1
        func gesture(_ script: MockGestureScript, expecting phase: WorkoutPhase, set: Int) {
            let frames = HeadphoneMotionEngine.buildMockFrames(for: script, startTs: ts)
            for frame in frames { coordinator.handleIncomingIMUSample(frame) }
            ts += Double(frames.count) / 50
            XCTAssertEqual(coordinator.snapshot.phase, phase)
            XCTAssertEqual(coordinator.snapshot.currentStep?.setIndex, set)
            XCTAssertEqual(card.latestState, coordinator.presentation)
        }

        coordinator.startWorkout(plan: .homeTest)
        gesture(.doubleTap, expecting: .ready, set: 1)
        coordinator.handlePrimaryAdvance()
        gesture(.nod, expecting: .active, set: 1)
        coordinator.handlePrimaryAdvance()
        let rest = coordinator.version
        session.onStatus?(.running)
        XCTAssertEqual(card.updateCalls.count, 3)
        XCTAssertEqual(card.latestState?.version, rest)
        gesture(.shake, expecting: .rest, set: 2)
        gesture(.nod, expecting: .rest, set: 2)

        func finishCountdown() async throws {
            let deadline = try XCTUnwrap(coordinator.snapshot.deadline)
            coordinator.perform(.endRest, expectedVersion: coordinator.version, now: deadline)
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertTrue(coordinator.snapshot.isExtraRestActive)
            XCTAssertTrue(coordinator.acceptsNod)
        }

        try await finishCountdown()
        ts = ProcessInfo.processInfo.systemUptime - 2
        gesture(.nod, expecting: .ready, set: 2)
        ts = ProcessInfo.processInfo.systemUptime
        gesture(.shake, expecting: .rest, set: 2)
        XCTAssertEqual(coordinator.snapshot.remainingSeconds, 30)
        coordinator.handlePause(reason: .manual)
        XCTAssertFalse(coordinator.acceptsNod)
        coordinator.handlePrimaryAdvance()
        XCTAssertTrue(coordinator.acceptsNod)
        gesture(.nod, expecting: .active, set: 2)
        gesture(.shake, expecting: .active, set: 2)
        coordinator.handlePrimaryAdvance()
        try await finishCountdown()
        coordinator.handlePause(reason: .manual)
        coordinator.handlePrimaryAdvance()
        XCTAssertTrue(coordinator.acceptsNod)
        XCTAssertNil(coordinator.shakeUntil)
        ts += 10
        gesture(.shake, expecting: .ready, set: 3)
        gesture(.nod, expecting: .active, set: 3)
        coordinator.handlePause(reason: .manual)
        gesture(.doubleTap, expecting: .paused, set: 3)
        coordinator.handlePrimaryAdvance()
        coordinator.perform(.skipSet, expectedVersion: coordinator.version)
        gesture(.nod, expecting: .ready, set: 1)
        coordinator.handlePrimaryAdvance()
        XCTAssertTrue(coordinator.presentation.isCountdown)
        gesture(.doubleTap, expecting: .active, set: 1)
        coordinator.handlePrimaryAdvance()
        XCTAssertEqual(coordinator.snapshot.phase, .rest)
        coordinator.handlePrimaryAdvance()
        coordinator.handlePrimaryAdvance()
        gesture(.doubleTap, expecting: .active, set: 2)
        coordinator.handlePrimaryAdvance()
        XCTAssertEqual(coordinator.snapshot.phase, .completed)
        XCTAssertEqual(card.latestState, coordinator.presentation)
        XCTAssertEqual(session.events, [.starting, .paused, .running, .paused, .running, .paused, .running])
        XCTAssertEqual(card.startCalls.count, 1)
        try await Task.sleep(for: .seconds(3.3))
        XCTAssertEqual(card.endAllCallCount, 1)
        XCTAssertEqual(session.events.last, .idle)
        let summary = try XCTUnwrap(coordinator.history.first)
        XCTAssertEqual(summary.healthStatus, .saved)
        XCTAssertEqual(session.saveCalls, 1)
        XCTAssertEqual(session.saved[summary.id], summary.timeline)
        XCTAssertEqual(summary.timeline?.entries.filter { $0.outcome == .completed }.count, 4)
        XCTAssertEqual(summary.timeline?.entries.filter { $0.outcome == .skipped }.count, 1)
    }

    @MainActor
    func testTwoWorkoutsSaveIndependentlyAndOnlyAfterStartingASet() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = SpyWorkoutSession()
        let store = JSONWorkoutHistoryStore(directory: directory)
        let coordinator = WorkoutCoordinator(
            planStore: JSONWorkoutPlanStore(directory: directory), historyStore: store,
            calibrationStore: JSONGestureCalibrationStore(directory: directory),
            imuRecorder: IMURecorder(directory: directory),
            liveActivity: SpyLiveActivityClient(), workoutSession: session, voiceEngine: SilentSpyVoice()
        )
        defer {
            coordinator.stopWorkout(saveHistory: false)
            try? FileManager.default.removeItem(at: directory)
        }
        coordinator.startWorkout(plan: .homeTest)
        coordinator.stopWorkout()
        XCTAssertNil(coordinator.history.first?.timeline)
        XCTAssertNil(coordinator.history.first?.healthStatus)

        let start = Date(timeIntervalSince1970: 1_800_000_000.125)
        var timed = try XCTUnwrap(WorkoutPlan.homeTest.blocks.last)
        timed.targetReps = 12 // A previous target can survive a switch to timed.
        coordinator.startWorkout(name: "Morning", blocks: [timed])
        coordinator.perform(.start, expectedVersion: coordinator.version, now: start)
        // A delayed wake crosses both deadlines. A stale Done must not start set 2.
        let next = start.addingTimeInterval(32.5)
        coordinator.perform(.complete, expectedVersion: coordinator.version, now: next)
        coordinator.perform(.start, expectedVersion: coordinator.version, now: next)
        coordinator.perform(.complete, expectedVersion: coordinator.version, now: next.addingTimeInterval(7))
        coordinator.stopWorkout()
        coordinator.stopWorkout()

        coordinator.startWorkout(name: "Evening", blocks: [timed])
        let later = start.addingTimeInterval(3600)
        coordinator.perform(.start, expectedVersion: coordinator.version, now: later)
        coordinator.perform(.complete, expectedVersion: coordinator.version, now: later.addingTimeInterval(4))
        coordinator.perform(.undo, expectedVersion: coordinator.version, now: later.addingTimeInterval(6))
        coordinator.perform(.complete, expectedVersion: coordinator.version, now: later.addingTimeInterval(8))
        coordinator.perform(.skipSet, expectedVersion: coordinator.version, now: later.addingTimeInterval(11))
        coordinator.reconcileOnForeground()
        try await Task.sleep(for: .milliseconds(100))

        let history = try store.loadSessions()
        XCTAssertEqual(history.count, 3)
        XCTAssertEqual(session.saveCalls, 2)
        XCTAssertEqual(session.saved.count, 2)
        let morning = try XCTUnwrap(history.first { $0.planName == "Morning" })
        let timeline = try XCTUnwrap(morning.timeline)
        XCTAssertEqual(timeline.startedAt, start)
        XCTAssertEqual(timeline.entries.map(\.kind), [.work, .rest, .extraRest, .work])
        XCTAssertEqual(timeline.entries.map(\.duration), [15, 10, 7.5, 7])
        XCTAssertEqual(timeline.entries.map(\.step.setIndex), [1, 2, 2, 2])
        XCTAssertEqual(session.saved[morning.id], timeline)
        XCTAssertEqual(morning.healthStatus, .saved)
        XCTAssertEqual(morning.results.map(\.work), [15, 7])
        XCTAssertEqual(morning.results.map(\.rest), [17.5, 0])
        let events = HealthWorkoutSession.events(for: timeline)
        XCTAssertEqual(events.map(\.type), Array(repeating: .segment, count: 4))
        XCTAssertEqual(events.map(\.dateInterval.duration), [15, 10, 7.5, 7])
        XCTAssertEqual(events.last?.metadata?["com.seekmi.jimmy.targetSeconds"] as? Int, 15)
        XCTAssertNil(events.last?.metadata?["com.seekmi.jimmy.targetReps"])
        XCTAssertEqual(events.last?.dateInterval.end, timeline.endedAt)
        let evening = try XCTUnwrap(history.first { $0.planName == "Evening" })
        XCTAssertEqual(evening.completedSets, 1)
        XCTAssertEqual(evening.timeline?.entries.filter { $0.outcome == .completed }.count, 1)
        XCTAssertEqual(evening.timeline?.entries.map(\.duration), [4, 2, 2, 3])
        XCTAssertEqual(evening.healthStatus, .saved)
    }

    func testSkipExerciseRecordsEveryRemainingSetWithoutAddingTime() throws {
        let machine = WorkoutStateMachine()
        let start = Date()
        machine.startWorkout(blocks: WorkoutPlan.homeTest.blocks, now: start)
        machine.triggerStart(now: start)
        var timeline = WorkoutTimeline(start: start, uptime: 100)
        for seconds in [5.0, 8.0] {
            let now = start.addingTimeInterval(seconds)
            let previous = machine.snapshot(now: now)
            let events = machine.skipCurrentExercise(now: now)
            timeline.transition(from: previous, to: machine.snapshot(now: now), events: events, steps: machine.steps, now: now)
        }
        XCTAssertEqual(machine.phase, .completed)
        XCTAssertEqual(timeline.entries.map(\.step.id), machine.steps.map(\.id))
        XCTAssertTrue(timeline.entries.allSatisfy { $0.outcome == .skipped })
        XCTAssertEqual(timeline.entries.map(\.duration), [5, 0, 0, 3, 0])
    }

    @MainActor
    func testManualEndKeepsTimelineWhenHealthFailsAndRetriesOneWrite() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = SpyWorkoutSession()
        session.failSave = true
        let store = JSONWorkoutHistoryStore(directory: directory)
        let coordinator = WorkoutCoordinator(
            planStore: JSONWorkoutPlanStore(directory: directory), historyStore: store,
            calibrationStore: JSONGestureCalibrationStore(directory: directory),
            imuRecorder: IMURecorder(directory: directory),
            liveActivity: SpyLiveActivityClient(), workoutSession: session, voiceEngine: SilentSpyVoice()
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        coordinator.startWorkout(plan: .homeTest)
        let uptime = ProcessInfo.processInfo.systemUptime
        coordinator.perform(.start, expectedVersion: coordinator.version)
        coordinator.handlePause(reason: .manual)
        coordinator.perform(.resume, expectedVersion: coordinator.version)
        coordinator.stopWorkout()
        try await Task.sleep(for: .milliseconds(100))
        let local = try XCTUnwrap(store.loadSessions().first)
        XCTAssertEqual(local.healthStatus, .failed)
        let timeline = try XCTUnwrap(local.timeline)
        XCTAssertGreaterThanOrEqual(timeline.imuStartTimestamp, uptime)
        XCTAssertEqual(timeline.entries.map(\.kind), [.work, .paused, .work])
        XCTAssertEqual(HealthWorkoutSession.events(for: timeline).map(\.type), [.segment, .pause, .resume, .segment])
        XCTAssertEqual(timeline.entries.last?.outcome, .stopped)
        session.failSave = false
        coordinator.saveToHealth(local.id)
        coordinator.saveToHealth(local.id)
        try await Task.sleep(for: .milliseconds(100))
        coordinator.saveToHealth(local.id)
        XCTAssertEqual(session.saveCalls, 2)
        XCTAssertEqual(try store.loadSessions().first?.healthStatus, .saved)
        XCTAssertEqual(session.saved[local.id], timeline)
        coordinator.saveToHealth(local.id, verifyOnly: true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(try store.loadSessions().first?.healthStatus, .verified)
        XCTAssertEqual(session.saveCalls, 2)
    }

    @MainActor
    func testScheduledDaySurvivesTravelAndPersistence() throws {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        var losAngeles = Calendar(identifier: .gregorian)
        losAngeles.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let day = DateComponents(year: 2026, month: 12, day: 28)
        let start = try XCTUnwrap(tokyo.date(from: day))
        let data = try JSONEncoder().encode(ScheduledDay(start, calendar: tokyo))
        let saved = try JSONDecoder().decode(ScheduledDay.self, from: data)
        XCTAssertEqual(saved.date(in: losAngeles), losAngeles.date(from: day))
    }

    @MainActor
    func testLocalJournalPreservesPlanCorrectionsAndSkippedSetsBeforeFirstStart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONWorkoutHistoryStore(directory: directory)
        let session = SpyWorkoutSession()
        let coordinator = WorkoutCoordinator(
            planStore: JSONWorkoutPlanStore(directory: directory), historyStore: store,
            calibrationStore: JSONGestureCalibrationStore(directory: directory),
            imuRecorder: IMURecorder(directory: directory),
            liveActivity: SpyLiveActivityClient(), workoutSession: session, voiceEngine: SilentSpyVoice()
        )
        coordinator.startWorkout(plan: .homeTest)
        coordinator.perform(.skipSet, expectedVersion: coordinator.version)
        coordinator.handlePrimaryAdvance()
        coordinator.handlePrimaryAdvance()
        let step = try XCTUnwrap(coordinator.lastCompletedStep)
        var log = try XCTUnwrap(coordinator.setLogs[step.id])
        XCTAssertEqual(log.reps, 5)
        log.reps = 3
        log.loadKg = 2.5
        coordinator.correctSet(log, step: step)
        coordinator.stopWorkout(syncHealth: false)
        let record = try XCTUnwrap(store.loadSessions().first)
        XCTAssertEqual(record.healthStatus, .localOnly)
        XCTAssertEqual(session.saveCalls, 0)
        XCTAssertEqual(record.results.count, 5)
        XCTAssertEqual(record.results[0].outcome, .skipped)
        XCTAssertEqual(record.results[1].log, log)
        XCTAssertEqual(record.results[2].label, "Not started")
        XCTAssertEqual(record.repeatPlan?.blocks.first?.targetReps, 5)
        log.reps = 4
        coordinator.correctSet(log, step: step, sessionID: record.id)
        XCTAssertEqual(try store.loadSessions().first?.results[1].log, log)
        var legacy = record
        legacy.plannedSteps = nil
        legacy.setLogs = nil
        legacy.skippedSteps = nil
        let decoded = try JSONDecoder().decode(WorkoutSessionSummary.self, from: JSONEncoder().encode(legacy))
        XCTAssertNil(decoded.results.first?.log)
        XCTAssertEqual(decoded.results.first?.step.targetReps, 5)
    }

    @MainActor
    func testActivityKitKeepsNewestWorkoutAfterRapidRestart() async throws {
        try XCTSkipUnless(ActivityAuthorizationInfo().areActivitiesEnabled &&
                          UIApplication.shared.applicationState == .active)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let coordinator = WorkoutCoordinator(
            planStore: JSONWorkoutPlanStore(directory: directory),
            historyStore: JSONWorkoutHistoryStore(directory: directory),
            calibrationStore: JSONGestureCalibrationStore(directory: directory),
            imuRecorder: IMURecorder(directory: directory), voiceEngine: SilentSpyVoice()
        )
        defer {
            coordinator.stopWorkout(saveHistory: false)
            try? FileManager.default.removeItem(at: directory)
        }
        let plan = WorkoutPlan.homeTest
        coordinator.startWorkout(plan: plan)
        coordinator.perform(.start, expectedVersion: coordinator.version)
        coordinator.stopWorkout(saveHistory: false)
        coordinator.startWorkout(plan: plan)
        coordinator.perform(.start, expectedVersion: coordinator.version)
        coordinator.perform(.complete, expectedVersion: coordinator.version)
        await coordinator.liveActivity.flush()

        let expected = coordinator.presentation
        XCTAssertEqual(expected.phase, .rest)
        for _ in 0..<30 {
            let activities = Activity<JimmyActivityAttributes>.activities.filter { $0.activityState == .active }
            if activities.count == 1, activities.first?.content.state.version == expected.version {
                XCTAssertEqual(activities.first?.content.state.phase, .rest)
                XCTAssertEqual(activities.first?.content.state.setBadge, "Set 2/3")
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("ActivityKit did not converge to the second workout. \(coordinator.eventLogs)")
    }

    @MainActor
    func testCalibrationResetRestoresStandardTapWindow() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONGestureCalibrationStore(directory: directory)
        let coordinator = WorkoutCoordinator(calibrationStore: store)
        var profile = GestureCalibrationProfile.defaultAirPods4
        profile.tapInterval = 0.2
        try coordinator.saveCalibrationProfile(profile)
        XCTAssertEqual(coordinator.gestureDetector.profile.tapInterval, 0.2)
        coordinator.resetCalibrationProfile()
        XCTAssertNil(try store.loadProfile())
        XCTAssertEqual(coordinator.gestureDetector.profile, .defaultAirPods4)
    }
}

private final class SilentSpyVoice: CoachVoiceProviding {
    func speak(_ text: String) {}
    func stop() {}
}
