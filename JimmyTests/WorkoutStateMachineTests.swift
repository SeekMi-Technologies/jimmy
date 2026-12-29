import XCTest
@testable import Jimmy

final class WorkoutStateMachineTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func sampleBlocks() -> [ExerciseBlock] {
        [
            ExerciseBlock(
                exerciseName: "Jump Rope (Single-Under)",
                imuLabel: "jump_rope_single",
                sets: 1,
                kind: .timed,
                targetDuration: 30,
                restSeconds: 0,
                transitionRestSeconds: 0
            ),
            ExerciseBlock(
                exerciseName: "Weighted Pull-Up",
                imuLabel: "weighted_pull_up",
                sets: 2,
                kind: .reps,
                targetReps: 6,
                loadKg: 15,
                restSeconds: 45,
                transitionRestSeconds: 60
            ),
            ExerciseBlock(
                exerciseName: "Push-Up",
                imuLabel: "push_up",
                sets: 2,
                kind: .reps,
                targetReps: 15,
                restSeconds: 30,
                transitionRestSeconds: 0
            )
        ]
    }

    func testDormTestMovesFromThirtySecondsOfHopsToTwoTwentyRepSets() {
        let sm = WorkoutStateMachine()
        _ = sm.startWorkout(blocks: WorkoutPlan.dormTest.blocks, now: t0)
        XCTAssertEqual(sm.currentStep?.imuLabel, "hops_in_place")
        _ = sm.triggerStart(now: t0)
        _ = sm.tick(now: t0.addingTimeInterval(29))
        XCTAssertEqual(sm.phase, .active)
        _ = sm.tick(now: t0.addingTimeInterval(30))
        var now = t0.addingTimeInterval(31)
        for label in ["push_up", "squat"] {
            XCTAssertEqual(sm.phase, .ready)
            XCTAssertEqual(sm.currentStep?.imuLabel, label)
            XCTAssertEqual(sm.currentStep?.targetReps, 20)
            _ = sm.triggerStart(now: now)
            now.addTimeInterval(40)
            _ = sm.tick(now: now)
            XCTAssertEqual(sm.phase, .active)
            _ = sm.completeActiveSet(now: now)
        }
        XCTAssertEqual(sm.phase, .completed)
    }

    func testIllegalTransitionsAreStrictNoOpsAcrossAllPhases() {
        let sm = WorkoutStateMachine()

        // 1. Idle phase: every action except startWorkout is a no-op.
        XCTAssertEqual(sm.phase, .idle)
        XCTAssertTrue(sm.triggerStart(now: t0).isEmpty)
        XCTAssertTrue(sm.completeActiveSet(now: t0).isEmpty)
        XCTAssertTrue(sm.undoRecentCompletion(now: t0).isEmpty)
        XCTAssertTrue(sm.skipCurrentExercise(now: t0).isEmpty)
        XCTAssertTrue(sm.addRestTime(seconds: 60, now: t0).isEmpty)
        XCTAssertTrue(sm.pause(reason: .manual, now: t0).isEmpty)
        XCTAssertTrue(sm.resume(now: t0).isEmpty)
        XCTAssertTrue(sm.tick(now: t0.addingTimeInterval(100)).isEmpty)
        XCTAssertEqual(sm.phase, .idle)

        // 2. Ready phase: completeActiveSet, resume, and non-positive addRestTime are no-ops.
        _ = sm.startWorkout(blocks: sampleBlocks(), now: t0)
        XCTAssertEqual(sm.phase, .ready)
        XCTAssertTrue(sm.completeActiveSet(now: t0).isEmpty)
        XCTAssertTrue(sm.resume(now: t0).isEmpty)
        XCTAssertTrue(sm.addRestTime(seconds: 0, now: t0).isEmpty)
        XCTAssertTrue(sm.addRestTime(seconds: -30, now: t0).isEmpty)
        XCTAssertEqual(sm.phase, .ready)

        // 3. Active phase: triggerStart, addRestTime, resume are no-ops.
        _ = sm.triggerStart(now: t0)
        XCTAssertEqual(sm.phase, .active)
        XCTAssertTrue(sm.triggerStart(now: t0).isEmpty)
        XCTAssertTrue(sm.addRestTime(seconds: 60, now: t0).isEmpty)
        XCTAssertTrue(sm.resume(now: t0).isEmpty)
        XCTAssertEqual(sm.phase, .active)

        // 4. Paused phase: triggerStart, completeActiveSet, skip, addRestTime, pause, tick are no-ops.
        _ = sm.pause(reason: .headphonesRemoved, now: t0.addingTimeInterval(5))
        XCTAssertEqual(sm.phase, .paused)
        XCTAssertTrue(sm.triggerStart(now: t0.addingTimeInterval(6)).isEmpty)
        XCTAssertTrue(sm.completeActiveSet(now: t0.addingTimeInterval(6)).isEmpty)
        XCTAssertTrue(sm.skipCurrentExercise(now: t0.addingTimeInterval(6)).isEmpty)
        XCTAssertTrue(sm.addRestTime(seconds: 60, now: t0.addingTimeInterval(6)).isEmpty)
        XCTAssertTrue(sm.pause(reason: .manual, now: t0.addingTimeInterval(6)).isEmpty)
        XCTAssertTrue(sm.tick(now: t0.addingTimeInterval(100)).isEmpty)
        XCTAssertEqual(sm.phase, .paused)

        // 5. Completed phase: every action is a no-op.
        let singleBlock = [
            ExerciseBlock(exerciseName: "Push-Up", imuLabel: "push_up", sets: 1, kind: .reps, targetReps: 10, restSeconds: 30)
        ]
        _ = sm.startWorkout(blocks: singleBlock, now: t0)
        _ = sm.triggerStart(now: t0)
        _ = sm.completeActiveSet(now: t0.addingTimeInterval(10))
        XCTAssertEqual(sm.phase, .completed)
        let afterUndo = t0.addingTimeInterval(20)
        XCTAssertTrue(sm.triggerStart(now: afterUndo).isEmpty)
        XCTAssertTrue(sm.completeActiveSet(now: afterUndo).isEmpty)
        XCTAssertTrue(sm.undoRecentCompletion(now: afterUndo).isEmpty)
        XCTAssertTrue(sm.skipCurrentExercise(now: afterUndo).isEmpty)
        XCTAssertTrue(sm.addRestTime(seconds: 60, now: afterUndo).isEmpty)
        XCTAssertTrue(sm.pause(reason: .manual, now: afterUndo).isEmpty)
        XCTAssertTrue(sm.resume(now: afterUndo).isEmpty)
        XCTAssertEqual(sm.phase, .completed)
    }

    func testRepsActiveSetNeverCountsDownWhileTimedSetAutoCompletesAtExactDuration() {
        let sm = WorkoutStateMachine()
        _ = sm.startWorkout(blocks: sampleBlocks(), now: t0)

        // Step 0: Timed jump rope (30s, rest=0)
        _ = sm.triggerStart(now: t0)
        XCTAssertEqual(sm.snapshot(now: t0.addingTimeInterval(10)).remainingSeconds, 20)
        XCTAssertEqual(sm.snapshot(now: t0.addingTimeInterval(10)).activeSetIndex, 1)
        XCTAssertTrue(sm.tick(now: t0.addingTimeInterval(29)).isEmpty)

        // At t=30s exact, timed set completes and with rest=0 advances straight to Ready for Weighted Pull-Up.
        let finishEvents = sm.tick(now: t0.addingTimeInterval(30))
        XCTAssertEqual(sm.phase, .ready)
        XCTAssertEqual(sm.currentStep?.imuLabel, "weighted_pull_up")
        XCTAssertEqual(sm.currentStep?.loadKg, 15)
        XCTAssertEqual(finishEvents.count, 2)

        // Step 1: Reps-based Weighted Pull-Up -> no countdown regardless of elapsed time.
        let startRepsAt = t0.addingTimeInterval(35)
        _ = sm.triggerStart(now: startRepsAt)
        XCTAssertEqual(sm.phase, .active)
        for delta in [1.0, 30.0, 120.0, 600.0] {
            let now = startRepsAt.addingTimeInterval(delta)
            XCTAssertTrue(sm.tick(now: now).isEmpty, "Reps set must never auto-complete on tick")
            let snap = sm.snapshot(now: now)
            XCTAssertEqual(snap.phase, .active)
            XCTAssertEqual(snap.remainingSeconds, 0, "Reps set must have no countdown")
            XCTAssertEqual(snap.elapsedSeconds, Int(delta))
            XCTAssertEqual(snap.activeIMULabel, "weighted_pull_up")
            XCTAssertEqual(snap.activeSetIndex, 1)
        }
    }

    func testRestCountdown15sWarningExtraTimeAndAddRestReArmsWarning() {
        let sm = WorkoutStateMachine()
        let blocks = [
            ExerciseBlock(exerciseName: "Pull-Up", imuLabel: "pull_up", sets: 2, kind: .reps, targetReps: 8, restSeconds: 40)
        ]
        _ = sm.startWorkout(blocks: blocks, now: t0)
        _ = sm.triggerStart(now: t0)
        _ = sm.completeActiveSet(now: t0.addingTimeInterval(20))
        XCTAssertEqual(sm.phase, .rest)
        XCTAssertEqual(sm.snapshot(now: t0.addingTimeInterval(20)).activeSetIndex, 0)

        // 15s warning fires exactly once at remaining == 15s (t = 20 + 25 = 45)
        XCTAssertTrue(sm.tick(now: t0.addingTimeInterval(44)).isEmpty)
        XCTAssertEqual(sm.tick(now: t0.addingTimeInterval(45)), [.restWarning15s])
        XCTAssertTrue(sm.tick(now: t0.addingTimeInterval(46)).isEmpty)

        // Extending rest by +60s re-arms the 15s warning for the new deadline (t = 20 + 100 = 120)
        let ext = sm.addRestTime(seconds: 60, now: t0.addingTimeInterval(50))
        XCTAssertEqual(ext, [.restExtended(addedSeconds: 60, totalRemaining: 70)])
        XCTAssertTrue(sm.tick(now: t0.addingTimeInterval(104)).isEmpty)
        XCTAssertEqual(sm.tick(now: t0.addingTimeInterval(105)), [.restWarning15s])

        // At t=120 rest finishes -> Ready + Extra Time accumulates
        let finished = sm.tick(now: t0.addingTimeInterval(120))
        XCTAssertEqual(finished.count, 1)
        XCTAssertEqual(sm.phase, .ready)
        XCTAssertEqual(sm.snapshot(now: t0.addingTimeInterval(138)).extraRestSeconds, 18)

        // Adding rest from Ready transitions back to Rest with fresh countdown
        _ = sm.addRestTime(seconds: 30, now: t0.addingTimeInterval(138))
        XCTAssertEqual(sm.phase, .rest)
        XCTAssertEqual(sm.snapshot(now: t0.addingTimeInterval(148)).remainingSeconds, 20)
    }

    func testPauseResumeFreezesTimersAcrossActiveTimedRestAndReadyExtraTime() {
        let sm = WorkoutStateMachine()
        let blocks = [
            ExerciseBlock(exerciseName: "Jump Rope", imuLabel: "jump_rope_single", sets: 2, kind: .timed, targetDuration: 60, restSeconds: 40)
        ]
        _ = sm.startWorkout(blocks: blocks, now: t0)
        _ = sm.triggerStart(now: t0)

        // Pause 20s into timed active set -> 40s remaining must stay frozen across 5-minute pause
        _ = sm.pause(reason: .headphonesRemoved, now: t0.addingTimeInterval(20))
        XCTAssertEqual(sm.snapshot(now: t0.addingTimeInterval(320)).activeIMULabel, "paused")
        _ = sm.resume(now: t0.addingTimeInterval(320))
        XCTAssertEqual(sm.phase, .active)
        XCTAssertEqual(sm.snapshot(now: t0.addingTimeInterval(320)).remainingSeconds, 40)

        // Complete set -> enter 40s rest -> pause after 10s -> resume 90s later -> 30s still remaining
        let restStart = t0.addingTimeInterval(360)
        _ = sm.completeActiveSet(now: restStart)
        _ = sm.pause(reason: .audioInterruption, now: restStart.addingTimeInterval(10))
        XCTAssertEqual(sm.snapshot(now: restStart.addingTimeInterval(100)).remainingSeconds, 30)
        _ = sm.resume(now: restStart.addingTimeInterval(100))
        XCTAssertEqual(sm.phase, .rest)
        XCTAssertEqual(sm.snapshot(now: restStart.addingTimeInterval(100)).remainingSeconds, 30)

        // Finish rest -> Ready -> accumulate 12s extra time -> pause for 50s -> extra time remains 12s
        let readyAt = restStart.addingTimeInterval(130)
        _ = sm.tick(now: readyAt)
        XCTAssertEqual(sm.phase, .ready)
        XCTAssertTrue(sm.snapshot(now: readyAt).isExtraRestActive)
        _ = sm.pause(reason: .manual, now: readyAt.addingTimeInterval(12))
        XCTAssertEqual(sm.snapshot(now: readyAt.addingTimeInterval(62)).extraRestSeconds, 12)
        _ = sm.resume(now: readyAt.addingTimeInterval(62))
        XCTAssertEqual(sm.snapshot(now: readyAt.addingTimeInterval(62)).extraRestSeconds, 12)
    }

    func testInitialReadyBeforeFirstSetNeverShowsExtraRest() {
        let sm = WorkoutStateMachine()
        let blocks = [
            ExerciseBlock(exerciseName: "Pull-Up", imuLabel: "pull_up", sets: 2, kind: .reps, targetReps: 8, restSeconds: 30)
        ]
        _ = sm.startWorkout(blocks: blocks, now: t0)
        XCTAssertEqual(sm.phase, .ready)

        // Waiting 20s before Set 1 starts must NOT show Extra Rest
        let beforeStart = sm.snapshot(now: t0.addingTimeInterval(20))
        XCTAssertFalse(beforeStart.isExtraRestActive)
        XCTAssertEqual(beforeStart.extraRestSeconds, 0)

        // After completing Set 1 and finishing Rest countdown -> Extra Rest activates
        _ = sm.triggerStart(now: t0.addingTimeInterval(20))
        _ = sm.completeActiveSet(now: t0.addingTimeInterval(50))
        _ = sm.tick(now: t0.addingTimeInterval(80))
        let afterRest = sm.snapshot(now: t0.addingTimeInterval(87))
        XCTAssertTrue(afterRest.isExtraRestActive)
        XCTAssertEqual(afterRest.extraRestSeconds, 7)
    }

    func testEndRestEarlyEntersReadyWithPreSetPromptAndSkipSetAdvancesOnlyOneSet() {
        let sm = WorkoutStateMachine()
        let blocks = [
            ExerciseBlock(exerciseName: "Pull-Up", imuLabel: "pull_up", sets: 3, kind: .reps, targetReps: 6, restSeconds: 60),
            ExerciseBlock(exerciseName: "Squat", imuLabel: "squat", sets: 2, kind: .reps, targetReps: 12, restSeconds: 60)
        ]
        _ = sm.startWorkout(blocks: blocks, now: t0)
        _ = sm.triggerStart(now: t0)
        _ = sm.completeActiveSet(now: t0.addingTimeInterval(20))
        XCTAssertEqual(sm.phase, .rest)
        XCTAssertEqual(sm.currentStep?.setIndex, 2)

        // Ending rest early must enter READY (emitting .restFinished) rather than jumping straight to ACTIVE
        let earlyEvents = sm.triggerStart(now: t0.addingTimeInterval(35))
        XCTAssertEqual(sm.phase, .ready)
        XCTAssertFalse(sm.snapshot(now: t0.addingTimeInterval(35)).isExtraRestActive)
        if case .restFinished(let step) = earlyEvents.first {
            XCTAssertEqual(step.setIndex, 2)
        } else {
            XCTFail("Expected .restFinished pre-set prompt when ending rest early")
        }

        // Skip Set advances only 1 set (Pull-Up 2/3 -> Pull-Up 3/3), NOT jumping to Squat
        _ = sm.skipCurrentSet(now: t0.addingTimeInterval(40))
        XCTAssertEqual(sm.phase, .ready)
        XCTAssertEqual(sm.currentStep?.exerciseName, "Pull-Up")
        XCTAssertEqual(sm.currentStep?.setIndex, 3)

        // Skipping Pull-Up 3/3 advances to Squat 1/2
        _ = sm.skipCurrentSet(now: t0.addingTimeInterval(45))
        XCTAssertEqual(sm.phase, .ready)
        XCTAssertEqual(sm.currentStep?.exerciseName, "Squat")
        XCTAssertEqual(sm.currentStep?.setIndex, 1)
    }

    func testExerciseChangeEntersFreeReadyWithoutCountdownOrExtraRest() {
        let sm = WorkoutStateMachine()
        let blocks = [
            ExerciseBlock(exerciseName: "Pull-Up", imuLabel: "pull_up", sets: 2, kind: .reps, targetReps: 6, restSeconds: 120),
            ExerciseBlock(exerciseName: "Push-Up", imuLabel: "push_up", sets: 2, kind: .reps, targetReps: 20, restSeconds: 90)
        ]
        _ = sm.startWorkout(blocks: blocks, now: t0)
        _ = sm.triggerStart(now: t0)
        // Set 1/2 -> Set 2/2 (same exercise): enters REST countdown
        _ = sm.completeActiveSet(now: t0.addingTimeInterval(20))
        XCTAssertEqual(sm.phase, .rest)
        XCTAssertEqual(sm.snapshot(now: t0.addingTimeInterval(20)).remainingSeconds, 120)

        // End Rest Early -> READY -> Start Set 2/2 -> Complete Set 2/2 (exercise change!)
        _ = sm.triggerStart(now: t0.addingTimeInterval(30))
        _ = sm.triggerStart(now: t0.addingTimeInterval(32))
        let changeEvents = sm.completeActiveSet(now: t0.addingTimeInterval(55))
        XCTAssertEqual(sm.phase, .ready, "Changing exercise must skip rest countdown and enter READY directly")
        XCTAssertEqual(sm.currentStep?.exerciseName, "Push-Up")
        XCTAssertEqual(sm.currentStep?.setIndex, 1)
        let waitSnap = sm.snapshot(now: t0.addingTimeInterval(100))
        XCTAssertFalse(waitSnap.isExtraRestActive, "Free exercise transition must not trigger Extra Rest")
        XCTAssertEqual(waitSnap.extraRestSeconds, 0)
        XCTAssertEqual(changeEvents.count, 2)
    }

    func testDelayedWakeCrossesBothDeadlinesExactlyOnce() {
        let sm = WorkoutStateMachine()
        let timed = ExerciseBlock(exerciseName: "Jump Rope", imuLabel: "rope", sets: 2,
                                  kind: .timed, targetDuration: 45, restSeconds: 60)
        for wakeTimes in [[45, 105, 115], [45, 115], [115]] {
            sm.startWorkout(blocks: [timed], now: t0)
            sm.triggerStart(now: t0)
            let events = wakeTimes.flatMap { sm.tick(now: t0.addingTimeInterval(Double($0))) }
            let snap = sm.snapshot(now: t0.addingTimeInterval(115))
            XCTAssertEqual(events, [.setCompleted(sm.steps[0], restSeconds: 60),
                                    .restFinished(nextStep: sm.steps[1])])
            XCTAssertEqual(snap.phase, .ready)
            XCTAssertEqual(snap.extraRestSeconds, 10)
            XCTAssertFalse(snap.canUndoCompletion)
        }
    }

    func testManualUndoFreezesTimedProgressAndExpiresOnNextStart() {
        let sm = WorkoutStateMachine()
        let timed = ExerciseBlock(exerciseName: "Plank", imuLabel: "plank", sets: 2,
                                  kind: .timed, targetDuration: 45, restSeconds: 60)
        sm.startWorkout(blocks: [timed], now: t0)
        sm.triggerStart(now: t0)
        sm.completeActiveSet(now: t0.addingTimeInterval(25))
        let undoAt = t0.addingTimeInterval(50)
        XCTAssertEqual(sm.undoRecentCompletion(now: undoAt), [.completionUndone(sm.steps[0])])
        XCTAssertEqual(sm.snapshot(now: undoAt).remainingSeconds, 20)
        sm.completeActiveSet(now: undoAt)
        sm.triggerStart(now: undoAt)
        XCTAssertTrue(sm.snapshot(now: undoAt).canUndoCompletion)
        sm.triggerStart(now: undoAt)
        XCTAssertTrue(sm.undoRecentCompletion(now: undoAt).isEmpty)
        sm.completeActiveSet(now: undoAt)
        XCTAssertEqual(sm.phase, .completed)
        XCTAssertTrue(sm.undoRecentCompletion(now: undoAt).isEmpty)
    }

    func testSkipExerciseJumpsPastAllRemainingSetsOfCurrentExercise() {
        let sm = WorkoutStateMachine()
        _ = sm.startWorkout(blocks: sampleBlocks(), now: t0)
        // Skip Jump Rope -> lands on Weighted Pull-Up set 1
        _ = sm.skipCurrentExercise(now: t0)
        XCTAssertEqual(sm.phase, .ready)
        XCTAssertEqual(sm.currentStep?.exerciseName, "Weighted Pull-Up")
        XCTAssertEqual(sm.currentStep?.setIndex, 1)

        // Skip Weighted Pull-Up -> jumps over BOTH sets to Push-Up set 1
        _ = sm.skipCurrentExercise(now: t0.addingTimeInterval(5))
        XCTAssertEqual(sm.phase, .ready)
        XCTAssertEqual(sm.currentStep?.exerciseName, "Push-Up")
        XCTAssertEqual(sm.currentStep?.setIndex, 1)

        // Skip final exercise -> transitions to .completed
        let lastSkip = sm.skipCurrentExercise(now: t0.addingTimeInterval(10))
        XCTAssertEqual(sm.phase, .completed)
        XCTAssertTrue(lastSkip.contains(.workoutCompleted))
    }
}
