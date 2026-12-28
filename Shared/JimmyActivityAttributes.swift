import ActivityKit
import Foundation
import SwiftUI

public enum WorkoutAction: String, Sendable {
    case start, complete, endRest, resume, addMinute, skipSet, skipExercise, undo

    public var title: String {
        switch self {
        case .start: return "Start"
        case .complete: return "Done"
        case .endRest: return "End Rest"
        case .resume: return "Resume"
        case .addMinute: return "+1 min"
        case .skipSet: return "Skip Set"
        case .skipExercise: return "Skip Exercise"
        case .undo: return "Undo Completion"
        }
    }
}

public extension WorkoutPhase {
    var primaryAction: WorkoutAction? {
        switch self {
        case .ready: return .start
        case .active: return .complete
        case .rest: return .endRest
        case .paused: return .resume
        case .idle, .completed: return nil
        }
    }

    var nodAction: WorkoutAction? { self == .rest ? nil : primaryAction }
    var canSkipSet: Bool { self == .ready || self == .rest || self == .active }
}

public struct JimmyActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var exerciseName: String
        public var setBadge: String
        public var targetBadge: String
        public var phase: WorkoutPhase
        public var timerStartDate: Date?
        public var timerEndDate: Date?
        public var pauseReason: PauseReason?
        public var frozenSeconds: Int?
        // A new UUID on each transition binds controls to one visit to one set,
        // even across undo, pause/resume, and restarting the same workout.
        public var version: UUID?
        public var shortSet: String?
        public var targetReps: Int?
        public var targetSeconds: Int?
        public var loadKg: Double?

        public var isExtraRest: Bool { phase == .ready && timerStartDate != nil && timerEndDate != nil }
        public var isCountdown: Bool { timerEndDate != nil && (phase == .active || phase == .rest) }
        public var canAddRest: Bool { phase == .rest || isExtraRest }
        public var title: String {
            switch phase {
            case .completed: return "Workout Complete"
            case .rest: return "Next · " + exerciseName
            default: return exerciseName
            }
        }

        public var detail: String {
            if phase == .rest || isExtraRest { return [setBadge, targetBadge].joined(separator: " · ") }
            if let loadKg { return setBadge + " · +" + loadKg.formatted() + " kg" }
            return setBadge
        }

        public var interval: ClosedRange<Date>? {
            guard isCountdown || isExtraRest, let start = timerStartDate, let end = timerEndDate,
                  start < end else { return nil }
            return start...end
        }

        public var metric: String {
            switch phase {
            case .idle: return "—"
            case .completed: return "Done"
            case .paused:
                if let frozenSeconds {
                    let prefix = timerStartDate == nil ? "" : "+"
                    return prefix + String(format: "%02d:%02d", frozenSeconds / 60, frozenSeconds % 60)
                }
                fallthrough
            case .ready, .active:
                if let targetSeconds { return String(format: "%02d:%02d", targetSeconds / 60, targetSeconds % 60) }
                if let targetReps { return "\(targetReps) reps" }
                return targetBadge
            case .rest: return "0:00"
            }
        }
    }

    public var workoutTitle: String

    public init(workoutTitle: String = "Jimmy Workout") {
        self.workoutTitle = workoutTitle
    }
}

extension JimmyActivityAttributes.ContentState {
    var color: Color {
        switch phase {
        case .ready: .mint
        case .active, .completed: .green
        case .rest: .cyan
        case .paused: .orange
        case .idle: .secondary
        }
    }
}

struct WorkoutProgress: View {
    let state: JimmyActivityAttributes.ContentState

    var body: some View {
        if state.isCountdown, let interval = state.interval {
            ProgressView(timerInterval: interval, countsDown: true) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.linear)
            .tint(state.color)
        }
    }
}

struct WorkoutMetric: View {
    let state: JimmyActivityAttributes.ContentState

    var body: some View {
        if let interval = state.interval {
            HStack(spacing: 0) {
                if state.isExtraRest { Text("+") }
                Text(timerInterval: interval, countsDown: state.isCountdown, showsHours: false)
            }
        } else {
            Text(state.metric)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
    }
}
