import Foundation

struct SetResult: Identifiable {
    let step: WorkoutStep
    let log: SetLog?
    var id: UUID { step.id }
    var outcome: WorkoutTimeline.Outcome?
    var work: TimeInterval = 0
    var rest: TimeInterval = 0

    var canEdit: Bool { outcome == .completed || (outcome == .stopped && work > 0) }

    var label: String {
        switch outcome {
        case .skipped: return "Skipped"
        case .stopped where work > 0: return "Stopped" + (log.map { " · " + $0.label } ?? "")
        case .completed:
            if let log, !log.label.isEmpty { return log.label }
            return step.kind == .timed ? "Done" : "Add reps"
        default: return "Not started"
        }
    }

    var timing: String {
        var parts = [String]()
        if work > 0 { parts.append("\(Int(work.rounded()))s work") }
        if rest > 0 { parts.append("\(Int(rest.rounded()))s rest") }
        if parts.isEmpty { return step.restSeconds > 0 ? "Planned rest \(step.restSeconds)s" : "—" }
        return parts.joined(separator: " · ")
    }
}

extension WorkoutSessionSummary {
    var results: [SetResult] {
        var rows = recordedSteps.map { SetResult(step: $0, log: setLogs?[$0.id]) }
        let indices = Dictionary(uniqueKeysWithValues: rows.indices.map { (rows[$0].id, $0) })
        for id in skippedSteps ?? [] {
            if let index = indices[id] { rows[index].outcome = .skipped }
        }
        // Rest intervals are tagged with the upcoming step in the motion timeline.
        // Display them after the work that earned the break, even across pauses.
        var previousWork: Int?
        for entry in timeline?.entries ?? [] {
            guard let index = indices[entry.step.id] else { continue }
            if entry.kind == .work {
                rows[index].work += entry.duration
                previousWork = index
            } else if entry.kind == .rest || entry.kind == .extraRest, let previousWork {
                rows[previousWork].rest += entry.duration
            }
            if let outcome = entry.outcome { rows[index].outcome = outcome }
        }
        return rows
    }

    var repeatPlan: WorkoutPlan? {
        guard let plannedSteps, !plannedSteps.isEmpty else { return nil }
        let blocks = plannedSteps.filter { $0.setIndex == 1 }.map { step in
            ExerciseBlock(exerciseName: step.exerciseName, imuLabel: step.imuLabel, sets: step.totalSets,
                          kind: step.kind, targetDuration: step.targetDuration, targetReps: step.targetReps,
                          loadKg: step.loadKg, restSeconds: step.restSeconds, symbolName: step.symbolName)
        }
        return WorkoutPlan(name: planName, blocks: blocks)
    }
}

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
