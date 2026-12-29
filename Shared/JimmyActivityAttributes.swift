import ActivityKit
import Foundation

public struct JimmyActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var exerciseName: String
        public var setBadge: String
        public var phase: WorkoutPhase
        public var countdownSeconds: Int
        public var extraRestSeconds: Int
        public var pauseReason: PauseReason?
        public var isResponseWindowOpen: Bool

        public init(
            exerciseName: String,
            setBadge: String,
            phase: WorkoutPhase,
            countdownSeconds: Int,
            extraRestSeconds: Int,
            pauseReason: PauseReason? = nil,
            isResponseWindowOpen: Bool = false
        ) {
            self.exerciseName = exerciseName
            self.setBadge = setBadge
            self.phase = phase
            self.countdownSeconds = countdownSeconds
            self.extraRestSeconds = extraRestSeconds
            self.pauseReason = pauseReason
            self.isResponseWindowOpen = isResponseWindowOpen
        }

        public var timerDisplay: String {
            switch phase {
            case .rest:
                return Self.formatSeconds(countdownSeconds)
            case .ready:
                return extraRestSeconds > 0 ? "+\(Self.formatSeconds(extraRestSeconds))" : "准备"
            case .active:
                return countdownSeconds > 0 ? Self.formatSeconds(countdownSeconds) : "进行中"
            case .paused:
                return "暂停"
            case .completed:
                return "完成"
            case .idle:
                return "--:--"
            }
        }

        public var primaryActionLabel: String {
            switch phase {
            case .ready: return "开始"
            case .active: return "完成本组"
            case .rest: return "提前开始"
            case .paused: return "继续"
            case .idle, .completed: return "开练"
            }
        }

        private static func formatSeconds(_ total: Int) -> String {
            let mins = total / 60
            let secs = total % 60
            return String(format: "%d:%02d", mins, secs)
        }
    }

    public var workoutTitle: String

    public init(workoutTitle: String = "Jimmy 训练") {
        self.workoutTitle = workoutTitle
    }
}
