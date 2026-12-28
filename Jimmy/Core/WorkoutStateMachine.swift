import Foundation

public enum StateMachineEvent: Equatable, Sendable {
    case workoutStarted(WorkoutStep)
    case setStarted(WorkoutStep)
    case setCompleted(WorkoutStep, restSeconds: Int)
    case completionUndone(WorkoutStep)
    case restWarning15s
    case restFinished(nextStep: WorkoutStep)
    case restExtended(addedSeconds: Int, totalRemaining: Int)
    case exerciseSkipped(skippedName: String, nextStep: WorkoutStep?)
    case paused(PauseReason)
    case resumed(WorkoutPhase)
    case workoutCompleted
}

public struct WorkoutStateSnapshot: Equatable, Sendable {
    public let phase: WorkoutPhase
    public let currentStep: WorkoutStep?
    public let stepIndex: Int
    public let totalSteps: Int
    public let elapsedSeconds: Int
    public let remainingSeconds: Int
    public let extraRestSeconds: Int
    public let isExtraRestActive: Bool
    public let isInResponseWindow: Bool
    public let canUndoCompletion: Bool
    public let undoRemainingSeconds: Int
    public let pauseReason: PauseReason?
    public let activeIMULabel: String
    public let activeSetIndex: Int
}

public final class WorkoutStateMachine: @unchecked Sendable {
    public static let responseWindowDuration: TimeInterval = 7.0
    public static let undoWindowDuration: TimeInterval = 8.0

    public private(set) var steps: [WorkoutStep] = []
    public private(set) var stepIndex: Int = 0
    public private(set) var phase: WorkoutPhase = .idle
    public private(set) var pauseReason: PauseReason?

    private var phaseStartedAt: Date = .distantPast
    private var restDurationSeconds: Int = 0
    private var hasEmitted15sWarning: Bool = false
    private var isExtraRestActive: Bool = false
    private var responseWindowEnd: Date = .distantPast

    private var undoDeadline: Date = .distantPast
    private var undoPreviousStepIndex: Int?
    private var undoPreviousActiveStart: Date?

    private var pausedFromPhase: WorkoutPhase?
    private var pausedAt: Date?

    public init() {}

    public var currentStep: WorkoutStep? {
        guard stepIndex >= 0, stepIndex < steps.count else { return nil }
        return steps[stepIndex]
    }

    @discardableResult
    public func startWorkout(blocks: [ExerciseBlock], now: Date = Date()) -> [StateMachineEvent] {
        let expanded = ExerciseBlock.expand(blocks)
        steps = expanded
        stepIndex = 0
        pauseReason = nil
        pausedFromPhase = nil
        pausedAt = nil
        clearUndo()

        guard let first = steps.first else {
            phase = .completed
            return [.workoutCompleted]
        }

        phase = .ready
        phaseStartedAt = now
        restDurationSeconds = 0
        hasEmitted15sWarning = false
        isExtraRestActive = false
        responseWindowEnd = now.addingTimeInterval(Self.responseWindowDuration)
        return [.workoutStarted(first)]
    }

    @discardableResult
    public func triggerStart(now: Date = Date()) -> [StateMachineEvent] {
        guard let step = currentStep else { return [] }
        switch phase {
        case .ready:
            clearUndo()
            phase = .active
            phaseStartedAt = now
            restDurationSeconds = 0
            hasEmitted15sWarning = false
            isExtraRestActive = false
            responseWindowEnd = .distantPast
            return [.setStarted(step)]
        case .rest:
            // Ending rest early enters READY first so the user gets the pre-set voice cue & prompt.
            clearUndo()
            phase = .ready
            phaseStartedAt = now
            restDurationSeconds = 0
            hasEmitted15sWarning = false
            isExtraRestActive = false
            responseWindowEnd = now.addingTimeInterval(Self.responseWindowDuration)
            return [.restFinished(nextStep: step)]
        default:
            return []
        }
    }

    @discardableResult
    public func completeActiveSet(now: Date = Date()) -> [StateMachineEvent] {
        guard phase == .active, let completedStep = currentStep else { return [] }

        undoPreviousStepIndex = stepIndex
        undoPreviousActiveStart = phaseStartedAt
        undoDeadline = now.addingTimeInterval(Self.undoWindowDuration)

        let isLastStep = stepIndex >= steps.count - 1
        if isLastStep {
            phase = .completed
            phaseStartedAt = now
            return [.setCompleted(completedStep, restSeconds: 0), .workoutCompleted]
        }

        let nextStep = steps[stepIndex + 1]
        let isChangingExercise = nextStep.blockID != completedStep.blockID
        stepIndex += 1
        isExtraRestActive = false
        // Free exercise transition (no rest countdown or extra-rest clock) when switching to a new exercise block.
        if isChangingExercise || completedStep.restSeconds <= 0 {
            phase = .ready
            phaseStartedAt = now
            restDurationSeconds = 0
            responseWindowEnd = now.addingTimeInterval(Self.responseWindowDuration)
            return [.setCompleted(completedStep, restSeconds: 0), .restFinished(nextStep: nextStep)]
        }

        phase = .rest
        phaseStartedAt = now
        restDurationSeconds = completedStep.restSeconds
        hasEmitted15sWarning = completedStep.restSeconds <= 15
        responseWindowEnd = .distantPast
        return [.setCompleted(completedStep, restSeconds: completedStep.restSeconds)]
    }

    @discardableResult
    public func undoRecentCompletion(now: Date = Date()) -> [StateMachineEvent] {
        guard now <= undoDeadline,
              let prevIndex = undoPreviousStepIndex,
              let prevStart = undoPreviousActiveStart,
              prevIndex < steps.count else {
            return []
        }

        stepIndex = prevIndex
        phase = .active
        phaseStartedAt = prevStart
        restDurationSeconds = 0
        hasEmitted15sWarning = false
        isExtraRestActive = false
        pauseReason = nil
        pausedFromPhase = nil
        pausedAt = nil
        clearUndo()
        return [.completionUndone(steps[prevIndex])]
    }

    /// Skips only the current set (advancing by 1 step) rather than the entire exercise block.
    @discardableResult
    public func skipCurrentSet(now: Date = Date()) -> [StateMachineEvent] {
        guard phase == .ready || phase == .rest || phase == .active,
              let current = currentStep else {
            return []
        }

        clearUndo()
        let skippedLabel = "\(current.exerciseName) \(current.setBadge)"
        let nextIndex = stepIndex + 1
        if nextIndex < steps.count {
            stepIndex = nextIndex
            phase = .ready
            phaseStartedAt = now
            restDurationSeconds = 0
            hasEmitted15sWarning = false
            isExtraRestActive = false
            responseWindowEnd = now.addingTimeInterval(Self.responseWindowDuration)
            return [.exerciseSkipped(skippedName: skippedLabel, nextStep: steps[nextIndex])]
        } else {
            phase = .completed
            phaseStartedAt = now
            isExtraRestActive = false
            return [.exerciseSkipped(skippedName: skippedLabel, nextStep: nil), .workoutCompleted]
        }
    }

    @discardableResult
    public func skipCurrentExercise(now: Date = Date()) -> [StateMachineEvent] {
        guard phase == .ready || phase == .rest || phase == .active,
              let current = currentStep else {
            return []
        }

        clearUndo()
        let skippedName = current.exerciseName
        let skippedBlockID = current.blockID
        if let nextIndex = steps[stepIndex...].firstIndex(where: { $0.blockID != skippedBlockID }) {
            stepIndex = nextIndex
            phase = .ready
            phaseStartedAt = now
            restDurationSeconds = 0
            hasEmitted15sWarning = false
            isExtraRestActive = false
            responseWindowEnd = now.addingTimeInterval(Self.responseWindowDuration)
            return [.exerciseSkipped(skippedName: skippedName, nextStep: steps[nextIndex])]
        } else {
            phase = .completed
            phaseStartedAt = now
            isExtraRestActive = false
            return [.exerciseSkipped(skippedName: skippedName, nextStep: nil), .workoutCompleted]
        }
    }

    @discardableResult
    public func addRestTime(seconds: Int, now: Date = Date()) -> [StateMachineEvent] {
        guard seconds > 0 else { return [] }
        switch phase {
        case .rest:
            restDurationSeconds += seconds
            let remaining = max(0, restDurationSeconds - Int(now.timeIntervalSince(phaseStartedAt)))
            if remaining > 15 {
                hasEmitted15sWarning = false
            }
            return [.restExtended(addedSeconds: seconds, totalRemaining: remaining)]
        case .ready where stepIndex > 0:
            phase = .rest
            phaseStartedAt = now
            restDurationSeconds = seconds
            hasEmitted15sWarning = seconds <= 15
            isExtraRestActive = false
            responseWindowEnd = .distantPast
            return [.restExtended(addedSeconds: seconds, totalRemaining: seconds)]
        default:
            return []
        }
    }

    @discardableResult
    public func pause(reason: PauseReason, now: Date = Date()) -> [StateMachineEvent] {
        guard phase == .ready || phase == .active || phase == .rest else { return [] }
        pausedFromPhase = phase
        pausedAt = now
        pauseReason = reason
        phase = .paused
        responseWindowEnd = .distantPast
        return [.paused(reason)]
    }

    @discardableResult
    public func resume(now: Date = Date()) -> [StateMachineEvent] {
        guard phase == .paused, let originalPhase = pausedFromPhase else { return [] }
        if let pausedAt {
            let pausedDuration = max(0, now.timeIntervalSince(pausedAt))
            phaseStartedAt = phaseStartedAt.addingTimeInterval(pausedDuration)
        }
        phase = originalPhase
        pauseReason = nil
        pausedFromPhase = nil
        pausedAt = nil
        if originalPhase == .ready {
            responseWindowEnd = now.addingTimeInterval(Self.responseWindowDuration)
        }
        return [.resumed(originalPhase)]
    }

    @discardableResult
    public func openResponseWindow(now: Date = Date()) -> Date {
        responseWindowEnd = now.addingTimeInterval(Self.responseWindowDuration)
        return responseWindowEnd
    }

    @discardableResult
    public func tick(now: Date = Date()) -> [StateMachineEvent] {
        var events: [StateMachineEvent] = []
        switch phase {
        case .active:
            if let step = currentStep,
               step.kind == .timed,
               let target = step.targetDuration {
                let elapsed = Int(now.timeIntervalSince(phaseStartedAt))
                if elapsed >= target {
                    events.append(contentsOf: completeActiveSet(now: now))
                }
            }
        case .rest:
            let elapsed = Int(now.timeIntervalSince(phaseStartedAt))
            let remaining = restDurationSeconds - elapsed
            if remaining <= 15 && remaining > 0 && !hasEmitted15sWarning {
                hasEmitted15sWarning = true
                events.append(.restWarning15s)
            }
            if remaining <= 0 {
                phase = .ready
                phaseStartedAt = now
                restDurationSeconds = 0
                hasEmitted15sWarning = false
                isExtraRestActive = true
                responseWindowEnd = now.addingTimeInterval(Self.responseWindowDuration)
                if let next = currentStep {
                    events.append(.restFinished(nextStep: next))
                }
            }
        default:
            break
        }
        return events
    }

    public func snapshot(now: Date = Date()) -> WorkoutStateSnapshot {
        let effectiveNow = (phase == .paused ? (pausedAt ?? now) : now)
        let elapsed = max(0, Int(effectiveNow.timeIntervalSince(phaseStartedAt)))

        let remaining: Int
        let extraRest: Int
        switch phase {
        case .rest:
            remaining = max(0, restDurationSeconds - elapsed)
            extraRest = 0
        case .active:
            if let target = currentStep?.targetDuration, currentStep?.kind == .timed {
                remaining = max(0, target - elapsed)
            } else {
                remaining = 0
            }
            extraRest = 0
        case .ready:
            remaining = 0
            extraRest = isExtraRestActive ? elapsed : 0
        case .paused:
            if pausedFromPhase == .rest {
                remaining = max(0, restDurationSeconds - elapsed)
                extraRest = 0
            } else if pausedFromPhase == .ready {
                remaining = 0
                extraRest = isExtraRestActive ? elapsed : 0
            } else {
                remaining = 0
                extraRest = 0
            }
        case .idle, .completed:
            remaining = 0
            extraRest = 0
        }

        let label: String
        switch phase {
        case .active:
            label = currentStep?.imuLabel ?? "active"
        case .rest, .ready:
            label = "rest"
        case .paused:
            label = "paused"
        case .idle, .completed:
            label = "idle"
        }

        let activeSetIndex: Int = (phase == .active) ? (currentStep?.setIndex ?? 0) : 0

        let undoRemaining = now <= undoDeadline ? max(1, Int(ceil(undoDeadline.timeIntervalSince(now)))) : 0

        return WorkoutStateSnapshot(
            phase: phase,
            currentStep: currentStep,
            stepIndex: stepIndex,
            totalSteps: steps.count,
            elapsedSeconds: elapsed,
            remainingSeconds: remaining,
            extraRestSeconds: extraRest,
            isExtraRestActive: isExtraRestActive,
            isInResponseWindow: now <= responseWindowEnd,
            canUndoCompletion: now <= undoDeadline,
            undoRemainingSeconds: undoRemaining,
            pauseReason: pauseReason,
            activeIMULabel: label,
            activeSetIndex: activeSetIndex
        )
    }

    private func clearUndo() {
        undoDeadline = .distantPast
        undoPreviousStepIndex = nil
        undoPreviousActiveStart = nil
    }
}
