import Foundation

extension WorkoutTimeline {
    var hasWork: Bool {
        entries.contains { $0.kind == .work && $0.duration > 0 }
    }

    mutating func transition(
        from previous: WorkoutStateSnapshot, to next: WorkoutStateSnapshot,
        events: [StateMachineEvent], steps: [WorkoutStep], now: Date
    ) {
        guard let step = previous.currentStep, let event = events.first else { return }
        switch event {
        case .setCompleted(_, let restSeconds):
            // One delayed tick can finish both the timed set and its entire break.
            let end = min(previous.deadline ?? now, now)
            append(.work, step: step, until: end, outcome: .completed)
            if restSeconds > 0, next.isExtraRestActive, let upcoming = next.currentStep {
                append(.rest, step: upcoming, until: next.phaseStartedAt)
            }
        case .completionUndone(let restored):
            if let index = entries.lastIndex(where: { $0.step.id == restored.id && $0.outcome == .completed }) {
                entries[index].outcome = nil
            }
            close(previous, at: now)
        case .restFinished:
            close(previous, at: next.phaseStartedAt)
        case .restExtended where previous.phase == .rest:
            break // Extending a running break keeps one continuous interval.
        case .exerciseSkipped:
            close(previous, at: now, outcome: .skipped)
            // Skip Exercise can pass several unstarted sets in the same instant.
            let stopIndex = next.phase == .completed ? steps.count : next.stepIndex
            for skipped in steps[(previous.stepIndex + 1)..<stopIndex] {
                append(.ready, step: skipped, until: now, outcome: .skipped)
            }
        default:
            close(previous, at: now)
        }
    }

    mutating func close(_ state: WorkoutStateSnapshot, at date: Date, outcome: Outcome? = nil) {
        guard let step = state.currentStep else { return }
        let kind: Kind
        switch state.phase {
        case .active: kind = .work
        case .rest: kind = .rest
        case .ready: kind = state.isExtraRestActive ? .extraRest : .ready
        case .paused: kind = .paused
        case .idle, .completed: return
        }
        append(kind, step: step, until: date, outcome: outcome)
    }

    private mutating func append(_ kind: Kind, step: WorkoutStep, until end: Date, outcome: Outcome? = nil) {
        let start = duration
        let finish = max(start, end.timeIntervalSince1970 - startEpoch)
        guard finish > start || outcome != nil else { return }
        entries.append(Entry(kind: kind, step: step, startOffset: start, endOffset: finish, outcome: outcome))
    }
}
