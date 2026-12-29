import Foundation

public enum ExerciseKind: String, Codable, Sendable, CaseIterable {
    case timed
    case reps
}

public struct ExerciseBlock: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let exerciseName: String
    public let imuLabel: String
    public let sets: Int
    public let kind: ExerciseKind
    public let targetDuration: Int?
    public let targetReps: Int?
    public let restSeconds: Int
    public let transitionRestSeconds: Int

    public init(
        id: UUID = UUID(),
        exerciseName: String,
        imuLabel: String,
        sets: Int,
        kind: ExerciseKind,
        targetDuration: Int? = nil,
        targetReps: Int? = nil,
        restSeconds: Int,
        transitionRestSeconds: Int? = nil
    ) {
        self.id = id
        self.exerciseName = exerciseName
        self.imuLabel = imuLabel
        self.sets = max(1, sets)
        self.kind = kind
        self.targetDuration = targetDuration
        self.targetReps = targetReps
        self.restSeconds = max(0, restSeconds)
        self.transitionRestSeconds = max(0, transitionRestSeconds ?? restSeconds)
    }

    public static func expand(_ blocks: [ExerciseBlock]) -> [WorkoutStep] {
        var steps: [WorkoutStep] = []
        for (blockIdx, block) in blocks.enumerated() {
            let isLastBlock = blockIdx == blocks.count - 1
            for setNumber in 1...block.sets {
                let isLastSetOfBlock = setNumber == block.sets
                let stepRest: Int
                if isLastBlock && isLastSetOfBlock {
                    stepRest = 0
                } else if isLastSetOfBlock {
                    stepRest = block.transitionRestSeconds
                } else {
                    stepRest = block.restSeconds
                }
                steps.append(
                    WorkoutStep(
                        exerciseName: block.exerciseName,
                        imuLabel: block.imuLabel,
                        setIndex: setNumber,
                        totalSets: block.sets,
                        kind: block.kind,
                        targetDuration: block.targetDuration,
                        targetReps: block.targetReps,
                        restSeconds: stepRest
                    )
                )
            }
        }
        return steps
    }
}

public struct WorkoutStep: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let exerciseName: String
    public let imuLabel: String
    public let setIndex: Int
    public let totalSets: Int
    public let kind: ExerciseKind
    public let targetDuration: Int?
    public let targetReps: Int?
    public let restSeconds: Int

    public init(
        id: UUID = UUID(),
        exerciseName: String,
        imuLabel: String,
        setIndex: Int,
        totalSets: Int,
        kind: ExerciseKind,
        targetDuration: Int? = nil,
        targetReps: Int? = nil,
        restSeconds: Int
    ) {
        self.id = id
        self.exerciseName = exerciseName
        self.imuLabel = imuLabel
        self.setIndex = setIndex
        self.totalSets = totalSets
        self.kind = kind
        self.targetDuration = targetDuration
        self.targetReps = targetReps
        self.restSeconds = restSeconds
    }

    public var setBadge: String {
        "\(setIndex)/\(totalSets)"
    }
}

public enum WorkoutPhase: String, Codable, Sendable, Equatable {
    case idle
    case ready
    case active
    case rest
    case paused
    case completed

    public var displayTitle: String {
        switch self {
        case .idle: return "未开始"
        case .ready: return "准备开始"
        case .active: return "训练中"
        case .rest: return "组间歇"
        case .paused: return "已暂停"
        case .completed: return "训练完成"
        }
    }
}

public enum PauseReason: String, Codable, Sendable, Equatable {
    case headphonesRemoved
    case audioInterruption
    case manual

    public var displayTitle: String {
        switch self {
        case .headphonesRemoved: return "耳机已摘下"
        case .audioInterruption: return "音频中断"
        case .manual: return "手动暂停"
        }
    }
}

public enum DemoWorkout {
    public static let stage1Sample: [ExerciseBlock] = [
        ExerciseBlock(
            exerciseName: "肩部热身",
            imuLabel: "warmup",
            sets: 1,
            kind: .timed,
            targetDuration: 15,
            restSeconds: 0,
            transitionRestSeconds: 0
        ),
        ExerciseBlock(
            exerciseName: "跳绳",
            imuLabel: "jump_rope",
            sets: 2,
            kind: .timed,
            targetDuration: 30,
            restSeconds: 20,
            transitionRestSeconds: 30
        ),
        ExerciseBlock(
            exerciseName: "引体向上",
            imuLabel: "pull_up",
            sets: 3,
            kind: .reps,
            targetReps: 8,
            restSeconds: 30,
            transitionRestSeconds: 45
        ),
        ExerciseBlock(
            exerciseName: "俯卧撑",
            imuLabel: "push_up",
            sets: 3,
            kind: .reps,
            targetReps: 15,
            restSeconds: 30,
            transitionRestSeconds: 0
        )
    ]
}
