import ActivityKit
import Foundation

public struct JimmyActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var exerciseName: String
        public var setBadge: String
        public var targetBadge: String
        public var phase: WorkoutPhase
        public var countdownSeconds: Int
        public var extraRestSeconds: Int
        public var timerStartDate: Date?
        public var timerEndDate: Date?
        public var isCountdown: Bool
        public var isExtraRest: Bool
        public var pauseReason: PauseReason?
        public var isResponseWindowOpen: Bool

        public init(
            exerciseName: String,
            setBadge: String,
            targetBadge: String = "",
            phase: WorkoutPhase,
            countdownSeconds: Int,
            extraRestSeconds: Int,
            timerStartDate: Date? = nil,
            timerEndDate: Date? = nil,
            isCountdown: Bool = false,
            isExtraRest: Bool = false,
            pauseReason: PauseReason? = nil,
            isResponseWindowOpen: Bool = false
        ) {
            self.exerciseName = exerciseName
            self.setBadge = setBadge
            self.targetBadge = targetBadge
            self.phase = phase
            self.countdownSeconds = countdownSeconds
            self.extraRestSeconds = extraRestSeconds
            self.timerStartDate = timerStartDate
            self.timerEndDate = timerEndDate
            self.isCountdown = isCountdown
            self.isExtraRest = isExtraRest
            self.pauseReason = pauseReason
            self.isResponseWindowOpen = isResponseWindowOpen
        }

        public var timerDisplay: String {
            switch phase {
            case .rest:
                return Self.formatSeconds(countdownSeconds)
            case .ready:
                return isExtraRest ? "+\(Self.formatSeconds(extraRestSeconds))" : "Ready"
            case .active:
                return countdownSeconds > 0 ? Self.formatSeconds(countdownSeconds) : "0:00"
            case .paused:
                return "Paused"
            case .completed:
                return "Done"
            case .idle:
                return "--:--"
            }
        }

        public var primaryActionLabel: String {
            switch phase {
            case .ready: return "Start"
            case .active: return "Done"
            case .rest: return "End Rest"
            case .paused: return "Resume"
            case .idle, .completed: return "Start"
            }
        }

        private static func formatSeconds(_ total: Int) -> String {
            let mins = total / 60
            let secs = total % 60
            return String(format: "%d:%02d", mins, secs)
        }
    }

    public var workoutTitle: String

    public init(workoutTitle: String = "Jimmy Workout") {
        self.workoutTitle = workoutTitle
    }
}
