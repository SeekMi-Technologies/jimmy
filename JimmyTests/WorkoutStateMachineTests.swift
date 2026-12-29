import XCTest
@testable import Jimmy

final class WorkoutStateMachineTests: XCTestCase {
    func testExerciseBlockExpansionHandlesWarmupZeroRestAndTransitionRest() {
        let blocks = [
            ExerciseBlock(exerciseName: "热身", imuLabel: "warmup", sets: 1, kind: .timed, targetDuration: 15, restSeconds: 0),
            ExerciseBlock(exerciseName: "引体向上", imuLabel: "pull_up", sets: 2, kind: .reps, targetReps: 8, restSeconds: 120, transitionRestSeconds: 180),
            ExerciseBlock(exerciseName: "俯卧撑", imuLabel: "push_up", sets: 2, kind: .reps, targetReps: 15, restSeconds: 90)
        ]

        let steps = ExerciseBlock.expand(blocks)
        XCTAssertEqual(steps.count, 5)
        XCTAssertEqual(steps[0].restSeconds, 0)
        XCTAssertEqual(steps[1].setBadge, "1/2")
        XCTAssertEqual(steps[1].restSeconds, 120)
        XCTAssertEqual(steps[2].setBadge, "2/2")
        XCTAssertEqual(steps[2].restSeconds, 180)
        XCTAssertEqual(steps[4].restSeconds, 0)
    }

    func testWarmupZeroRestAdvancesDirectlyToNextStepReady() {
        let sm = WorkoutStateMachine()
        let t0 = Date(timeIntervalSince1970: 1_000)
        let blocks = [
            ExerciseBlock(exerciseName: "热身", imuLabel: "warmup", sets: 1, kind: .timed, targetDuration: 10, restSeconds: 0),
            ExerciseBlock(exerciseName: "跳绳", imuLabel: "jump_rope", sets: 1, kind: .timed, targetDuration: 30, restSeconds: 0)
        ]

        _ = sm.startWorkout(blocks: blocks, now: t0)
        _ = sm.triggerStart(now: t0.addingTimeInterval(1))
        let events = sm.tick(now: t0.addingTimeInterval(11))

        XCTAssertEqual(sm.phase, .ready)
        XCTAssertEqual(sm.currentStep?.exerciseName, "跳绳")
        XCTAssertTrue(events.contains {
            if case .restFinished(let next) = $0 { return next.exerciseName == "跳绳" }
            return false
        })
    }

    func testRestCountdown15sWarningExtraTimeAndAddRestTime() {
        let sm = WorkoutStateMachine()
        let t0 = Date(timeIntervalSince1970: 2_000)
        let blocks = [
            ExerciseBlock(exerciseName: "引体向上", imuLabel: "pull_up", sets: 2, kind: .reps, targetReps: 8, restSeconds: 30)
        ]

        _ = sm.startWorkout(blocks: blocks, now: t0)
        _ = sm.triggerStart(now: t0)
        _ = sm.completeActiveSet(now: t0.addingTimeInterval(10))
        XCTAssertEqual(sm.phase, .rest)

        let warnEvents = sm.tick(now: t0.addingTimeInterval(25))
        XCTAssertEqual(warnEvents, [.restWarning15s])

        let doneEvents = sm.tick(now: t0.addingTimeInterval(40))
        XCTAssertEqual(sm.phase, .ready)
        XCTAssertEqual(doneEvents.count, 1)

        // Extra time accumulates automatically while waiting in Ready
        let extraSnap = sm.snapshot(now: t0.addingTimeInterval(55))
        XCTAssertEqual(extraSnap.extraRestSeconds, 15)

        // "Add 1 minute" from Extra Time transitions cleanly back to Rest
        _ = sm.addRestTime(seconds: 60, now: t0.addingTimeInterval(55))
        XCTAssertEqual(sm.phase, .rest)
        XCTAssertEqual(sm.snapshot(now: t0.addingTimeInterval(55)).remainingSeconds, 60)
    }

    func testUndoWithin3SecondsRestoresActiveSetAndExpiresAfter3Seconds() {
        let sm = WorkoutStateMachine()
        let t0 = Date(timeIntervalSince1970: 3_000)
        let blocks = [
            ExerciseBlock(exerciseName: "俯卧撑", imuLabel: "push_up", sets: 2, kind: .reps, targetReps: 15, restSeconds: 60)
        ]

        _ = sm.startWorkout(blocks: blocks, now: t0)
        _ = sm.triggerStart(now: t0)
        _ = sm.completeActiveSet(now: t0.addingTimeInterval(20))
        XCTAssertEqual(sm.phase, .rest)
        XCTAssertEqual(sm.stepIndex, 1)

        // Undo at +2.5s succeeds
        let undone = sm.undoRecentCompletion(now: t0.addingTimeInterval(22.5))
        XCTAssertEqual(undone.count, 1)
        XCTAssertEqual(sm.phase, .active)
        XCTAssertEqual(sm.stepIndex, 0)

        // Complete again, then try undo after 3.5s -> ignored
        _ = sm.completeActiveSet(now: t0.addingTimeInterval(30))
        let lateUndo = sm.undoRecentCompletion(now: t0.addingTimeInterval(33.5))
        XCTAssertTrue(lateUndo.isEmpty)
        XCTAssertEqual(sm.phase, .rest)
    }

    func testSkipExerciseAndPauseResumeFreezesCountdown() {
        let sm = WorkoutStateMachine()
        let t0 = Date(timeIntervalSince1970: 4_000)
        let blocks = [
            ExerciseBlock(exerciseName: "引体向上", imuLabel: "pull_up", sets: 3, kind: .reps, targetReps: 8, restSeconds: 60),
            ExerciseBlock(exerciseName: "俯卧撑", imuLabel: "push_up", sets: 2, kind: .reps, targetReps: 15, restSeconds: 60)
        ]

        _ = sm.startWorkout(blocks: blocks, now: t0)
        _ = sm.skipCurrentExercise(now: t0.addingTimeInterval(2))
        XCTAssertEqual(sm.currentStep?.exerciseName, "俯卧撑")
        XCTAssertEqual(sm.currentStep?.setIndex, 1)

        _ = sm.triggerStart(now: t0.addingTimeInterval(3))
        _ = sm.completeActiveSet(now: t0.addingTimeInterval(13))
        XCTAssertEqual(sm.phase, .rest)

        // Pause after 10s of rest (50s remaining), stay paused for 25s, then resume
        _ = sm.pause(reason: .headphonesRemoved, now: t0.addingTimeInterval(23))
        XCTAssertEqual(sm.phase, .paused)
        XCTAssertEqual(sm.snapshot(now: t0.addingTimeInterval(40)).remainingSeconds, 50)

        _ = sm.resume(now: t0.addingTimeInterval(48))
        XCTAssertEqual(sm.phase, .rest)
        XCTAssertEqual(sm.snapshot(now: t0.addingTimeInterval(48)).remainingSeconds, 50)
    }
}
